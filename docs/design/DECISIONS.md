# Decision log

Append-only. Each entry: context → decision → consequence. New questions during the
rewrite are answered here by the implementer using the principles in `AUTONOMY.md`,
not by asking the maintainer, unless the question is in the escalation list.

## D-001 Rewrite, not migrate (2026-09-29)
Context: 60k of 90k lines slated for deletion; branches diverged in those files.
Decision: greenfield monorepo; LocalMath and MakiePotts imported with history; frozen
`origin/main` set as scientific reference. Consequence: no conflict resolution in legacy
compiler/execution code.

## D-002 Monorepo home
Decision: `Potts.jl` on GitHub becomes the monorepo (in place). During the rewrite all
work lands on branch `monorepo`; `main` is untouched until cut-over. Legacy history
reachable via `legacy/*` tags. Other repos archived read-only after cut-over.

## D-003 Compatibility break
Decision: pre-migration trajectories and checkpoints match statistically, not bitwise.
Versions: Potts 0.4.0, CorePotts 0.3.0, LocalMath 0.3.0, MakiePotts 0.4.0,
PottsModels 0.2.0.

## D-004 Package names
Decision: keep LocalMath, CorePotts, Potts, MakiePotts, PottsModels. No renames.

## D-005 RNG
Decision: Philox4x32-10, 64-bit key from (seed, replica, repeat), 128-bit counter
(mcs, phase_round, entity, stream|draw). Streams assigned by codegen from namespaced
operation keys. Rationale: 32-bit multiplies are native on all GPUs; address semantics
preserved.

## D-006 Deterministic acceptance across backends
Decision: package-owned pure-Julia `exp` (no fast-math) in Metropolis; bitwise CPU/GPU
parity for the same scalar type is a tested guarantee. Base `exp` may be selected by
`fast_math = true` (opt-in, parity not guaranteed).

## D-007 Scalar types
Decision: `Float64` default on CPU, `Float32` default on GPU, `scalar_type` keyword
overrides. Parity claims are per scalar type.

## D-008 Checkerboard coloring
Decision: stride `s = max_read_radius + 1` per axis from footprint analysis (Moore
contact → 4 colors in 2D, not 9). Conflict rule: mutual-maxima cell claims. Dynamics
difference from sequential documented; sequential is the fidelity reference.

## D-009 Default algorithm
Decision: `SequentialCPM` default on CPU; `CheckerboardCPM` required on GPU. `solve`
without an algorithm on a GPU backend errors with a message naming `CheckerboardCPM`.

## D-010 Failure semantics
Decision: device status word + `ReturnCode.Failure`; phases validate before writing so
the last MCS boundary is consistent. No per-color shadow copies, no receipts.

## D-011 Lifecycle gating
Decision: device-side candidate count; all lifecycle kernels early-exit on zero. No
host sync per MCS.

## D-012 Parameters
Decision: `PottsParameters{T,NT,D,C}` (tunable `NTuple{NT,T}`, discrete, constant).
Structural parameters are literals in generated code; changing them rebuilds the
problem.

## D-013 State layout
Decision: structure-of-arrays `CPMState` with `NamedTuple`s keyed by model names.
Cell capacity grows by host reallocation at MCS boundaries.

## D-014 Codegen mechanism
Decision: Symbolics `toexpr` + custom lowering rules for Potts primitives (gathers,
trackers, draws, CSR reads), assembled into one `Expr` per generated function, compiled
via RuntimeGeneratedFunction + `drop_expr`. `eval_expression`/`eval_module` and
`expression = Val(true)` supported as in MTK. `cse = true` default.

## D-015 Symbolic front end dependency

Amended by D-256: full ModelingToolkit is no longer an extension; `PottsModelingToolkitExt` was removed, and Potts depends on ModelingToolkitBase only.

Decision: ModelingToolkitBase (not full ModelingToolkit) in Potts; full MTK,
MethodOfLines, Unitful, Metal, CUDA as extensions.

## D-016 Fingerprint

Amended by D-257 (item 1): the field part of the fingerprint is the printed semantic LatticeFields IR after pass 2 plus the storage layout, not the fields' generated code; the CPM part still hashes generated code.

Decision: one `UInt64` fingerprint = hash(generated code strings, structural parameters,
lattice, scalar type). Used only for checkpoint compatibility.

## D-017 Native components
Decision: init-once integrators coupled via SII; per-cell ODEs batched; Metal via
`EnsembleGPUKernel`. Scheduling phases kept.

## D-018 MakiePotts
Decision: stays `lib/MakiePotts`; reads through public accessors; gains `plot(sol)`.
Its `SPLIT_PROVENANCE.md` and render-frame contract are kept.

## D-019 Testing tools
Decision: ParallelTestRunner with `GROUP` (Core, QA, GPU, Reference); Aqua,
ExplicitImports, JET, AllocCheck in QA; Downgrade CI; AirspeedVelocity for benchmarks;
JuliaFormatter `style = "sciml"`.

## D-020 GPU testing
Decision: the GPU group runs locally (Metal) before every merge, by the implementer;
hosted GPU CI is a later addition and not a blocker.

## D-021 Reference environment (superseded by D-048)
Decision: `reference/Project.toml` + committed `reference/Manifest.toml` pin the legacy
set (LocalMath 041b930, CorePotts 6ec7316, Potts 427dc2e2, PottsModels de97149,
MakiePotts a8a025f) by git revision. The only committed Manifest. Reference tests run
in the `Reference` group only.

## D-022 Parity dispute rule (superseded by D-048)
Decision: if the new implementation disagrees with the reference beyond statistical
tolerance, the brute-force oracle decides. If the oracle sides with the new code, the
discrepancy is recorded here with evidence and the reference is marked wrong for that
observable. If the oracle sides with the reference, the new code is a bug.

## D-023 Talks and studies
Decision: SCDPotts, LocalMathSCD, SCDslides move to a separate `PottsStudies` git
repository pinned to the reference set; not part of the monorepo. KaimonCompilerTools
stays standalone.

## D-024 Legacy repos and branches
Decision: after tags are pushed, archived branches are deleted locally and remotely and
stale worktrees pruned. Legacy repos are archived on GitHub after cut-over.

## D-025 What must never happen without the maintainer
- force-pushing or rewriting `main` of any repository (cut-over is the one planned
  instance, and it is pre-authorized only when AUTONOMY.md's cut-over checklist passes)
- deleting a GitHub repository
- changing scientific semantics of a published model beyond D-003/D-008 without a
  decision entry citing the oracle evidence

## D-026 Authoring surface (2026-09-29)
Decision: the surface in `AUTHORING.md`. Global-H authoring (`@energy domain => expr`)
with symbolic ΔH derivation and a compiler-generated `total_energy` self-check; MTK
syntax for all differential equations (`D(x) ~ …`, lattice operators `Δ`, `∇`); updates
as equations with `Pre`; generator comprehensions over relations replace gather/fold;
`@potts_model` mirrors `@mtkmodel` and lowers to plain constructors. Coexistence with
MTK/SciML over replacement.

## D-027 Lattices and neighborhoods
Decision: N-dimensional lattices (1D/2D/3D tested), per-axis boundaries and spacing,
neighborhoods of any order (`Moore(k)`, `VonNeumann(k)`, `Ball(r)`, `Shell(k)`,
`Stencil`, weighted variants). Checkerboard stride derives from the declared orders.

## D-028 Renames
Decision: the table in `AUTHORING.md` §9 is authoritative; old names are not kept as
aliases.

## D-029 Performance over exact playback (2026-09-29, maintainer principle)
Principle: take inspiration from the best high-level features; disregard guarantees
that cost performance. Exact trajectory playback is not a product goal.
Decisions:
- **Supersedes D-006.** Metropolis uses native `exp` (fast math allowed on GPU). CPU/GPU
  agreement is statistical, not bitwise.
- Same seed + same backend + same scalar type → same run is kept, because the counter RNG
  makes it free; it is a debugging aid, not a published guarantee.
- Checkpoints resume a statistically correct continuation; bitwise split == straight is
  not required (tests assert state round-trips exactly, not trajectories).
- No ordered/canonical reductions on the hot path when a relaxed atomic suffices;
  LocalMath's `CanonicalLeftFold` remains available, never the default in CorePotts.
- Filter for importing legacy features: a feature is carried over only if its
  steady-state cost is ~zero or it is scientifically essential.

## D-030 Julia-only coupling and dependencies (2026-09-29, maintainer principle)
Decision: every runtime dependency and every coupling target is a Julia package.
Intracellular models couple through ModelingToolkit (ODE/SDE/DAE/jump systems),
Catalyst.jl, JumpProcesses.jl, SBMLToolkit.jl (for SBML import) and COBREXA.jl (flux
balance); PDEs through MTK/MethodOfLines or built-in lattice stencils. No Python,
RoadRunner, Antimony, MaBoSS, Tissue Forge or other non-Julia runtimes. Binary
artifacts (JLLs) pulled transitively by Julia packages are acceptable; importers for
foreign model formats (e.g. MorpheusML, PIFF) are allowed if written in pure Julia.

## D-031 Legacy-spec adjudication (2026-09-29)
Decision: `research/legacy-spec-adjudication.md` is adopted. Fixes F1–F13 (RNG key and
generation, stable stream hashes, checkerboard claim sets and write footprint, medium
never claimed, non-finite ΔH status, 1 MCS = N attempts, Float32 default everywhere,
per-kind extinction default `:retire`, deferred creations on capacity exhaustion,
exact-lookup `sol(t)`, tolerance-based ΔH self-check) are applied to INTERNALS.md.
Adopted features are scheduled in ROADMAP.md. Rejections are recorded with reasons.
Supersedes D-007 (scalar defaults) and the `attempts_per_site` parts of D-008/AUTHORING.

## D-032 Morpheus and CompuCell3D research (2026-09-29)
Decision: AUTHORING.md §12 is adopted (from `research/morpheus-gaps.md` and
`research/cc3d-gaps.md`). Highlights: `NeighborOrder(k)` replaces `Shell(k)`; unordered
contact pairs counted once; contacts may read both owners' cell state (non-local claim
set); per-length energy normalization; per-kind/per-cell temperature with `combine`;
unified `offset` (CompuCell3D offset = −Morpheus yield); proposal-scope `δcentroid`,
`normal`, `velocity`; neighbor-cell iteration with interface lengths; cell-level field
reductions; CompuCell3D shape descriptors; kind-dependent diffusion, quasi-steady
fields, secretion/uptake helpers, per-face field BCs, `@brownians`; kind-scoped ODE
blocks and pure-Julia intracellular components; division with `daughter` index and
state-oriented planes; `@terminate`; hexagonal geometry and irregular domains promoted
from deferred; PIFF and pure-Julia MorpheusML import. Portability semantics per §12.9.

## D-033 CorePotts phases are generated KA kernels; LocalMath is optional
Evidence (2026-09-29, M1 Pro, Julia 1.12.6): one periodic 5-point Laplacian, 256².

| | first execution | warm |
|---|---|---|
| LocalMath (`@localmath` + `@prepare` + `execute!`) | 8.2 s (law 3.0 s, prepare 5.0 s) | 1.77 ms |
| plain KernelAbstractions kernel | 0.16 s | 0.31 ms |

At 1024² with 8 threads the warm times are 7.2 ms and 1.2 ms.

Decision:
- Synchronous site and cell updates, history pushes and field steps run as plain KA
  kernels generated like `delta_H`, through a phase protocol
  `phase(st, p, ctx, key, mcs, backend)` (INTERNALS §1.6).
- CorePotts does not depend on LocalMath.
- LocalMath stays in the monorepo, tested, as an optional stage-program runtime for the
  laws plain kernels express poorly (ordered folds, bounded collections, keyed reductions
  with provenance). A LocalMath prepared plan is wrapped as a phase.
- Supersedes INTERNALS §3's "used by CorePotts for…" list. Reversible if LocalMath's
  first-execution and warm costs reach parity.

## D-034 Act model mean and legacy connectivity semantics (Act part superseded by D-049)
- **Act mean.** Legacy Potts averages activity as `exp(mean(log1p a)) − 1`. The published
  model (Niculescu et al. 2015, Artistoo) uses the plain geometric mean, which is zero if any
  owned neighbour has zero activity. `act_mean`/`act_delta` default to the published plain
  mean; `shifted = true` reproduces legacy and is used in the parity tests.
- **Merks connectivity.** Legacy counts out-of-domain ring sites as medium: CorePotts
  6ec7316 returns owner 0 for an absent neighbour, and `typemin` only when the offset is
  missing from the relation. A literal reading of the Potts.jl call site suggested
  "reject at walls", but that ratchets cells against closed walls (mean volume 11.4 against
  legacy 7.8 at MCS 40). The port follows the executed semantics, and parity passes.

## D-035 Lifecycle: one 4-byte readback per checked MCS
INTERNALS §1.7 asked for a lifecycle with no host synchronization. Lowest-first id reuse,
capacity deferral and exact tracker rebuilds are sequential, host-shaped work. Doing them
on-device needs device-wide scans, plus 64-bit atomics that Metal lacks.

Decision:
- A model with a `Lifecycle` runs one trigger kernel per checked MCS (`every`) and reads
  back the 4-byte event count. Quiet MCS end there.
- Event MCS plan ids on the host, run partition/removal/rule kernels, and rebuild
  trackers exactly on the host.
- Models without a lifecycle pay nothing. Cost is under 1% at publication scale.
  Revisit if profiling shows lifecycle syncs matter.

## D-036 Compartments are a cluster id per cell, not a second level of ownership
CompuCell3D's compartments put `clusterId` on every cell; Morpheus has no equivalent.
A two-level lattice (site → compartment → cell) would double every ownership read in the
hot loop.

Decision:
- `st.cell.cluster[c]` names each cell's cluster by a live member (the root, lowest id
  after normalization); a lone cell is its own cluster, and free slots are their own.
- Internal vs external contact energies are plain model code
  (`same_cluster(st.cell, a, b) ? Jint : J`), so the symbolic layer needs no new
  construct: it becomes a conditional on a cell quantity.
- Cluster volume and surface are trackers indexed by cluster id, committed atomically so
  they stay exact under checkerboard. Energies read exact values only with
  `cluster_claims` (the `link_claims` trade: at most one change per cluster per color).
- `Lifecycle(…; clusters = true)` divides clusters as a unit. The root's trigger decides;
  the host evaluates the plane on cluster moments (planning is host-side already, D-035);
  every member splits along it through the cluster centroid; daughters form a new
  cluster. Without it, compartments divide alone and daughters stay in the cluster.
- Lifecycle events re-root clusters whose root died.

## D-037 Symbolic front end: implementation choices (M3 first slice)
- **IR.** Symbolics expressions, every model quantity tagged with an `Info` metadata
  record (role: param, kindtable, site/cell/model/field variable, builtin, bound). The
  metadata survives `substitute`/`expand`. Variables are MTK-style `x(t)`, so `D(x)`,
  `Pre(x)` and `~` come from ModelingToolkitBase unchanged.
- **Macro.** `@potts_model` is sugar for a constructor. Section bodies run as ordinary
  Julia with built-ins and DSL words bound locally (nothing but the entry points is
  exported). A syntactic rewrite turns `x[i]` into `at`/`at2`, `&&`/`||`/`!` into `&`/`|`/`!`,
  ternaries into `ifelse`, and `fold(body for n in R(s) if cond)` into a `gather` term.
- **Codegen emits its own neighbour loops.** It does not call `contact_delta`: `weight` may
  appear anywhere in a contact term, and the surface δ is fused into the contact loop
  when the relations coincide. Cell-term deltas are `E(q+δq) − E(q)`, expanded when
  that is cheaper by operation count (the volume term becomes `λ(1 ∓ 2(V − V₀))`).
- **Contact terms** are symmetrized unless structurally symmetric. Kind tables used in
  them must be symmetric: compared up to index order symbolically, and checked against
  their values at `PottsProblem`.
- **`total_energy`** sums cell terms over every cell slot: an emptied cell keeps
  `E(volume = 0)`, matching the ΔH of the copy that emptied it (legacy/CC3D semantics).
  The self-check `ΔE == H(after) − H(before)` is exact (0.0) on all four models.
- **Deterministic generated code.** Generated names are derived from model content
  (never `gensym`), so rebuilding a problem yields the same RuntimeGeneratedFunction type
  and never recompiles. Found when per-seed rebuilds cost 18 s in the parity tests.
- **Deferred.** No-extinction is an explicit `@constraint no_extinction`, not a default
  (the legacy published models allow extinction). The proposal relation stays on the
  algorithm (`SequentialCPM(; proposal)`), and the `@sweep` law is not yet propagated
  (Metropolis with offset 0 is the default everywhere).

## D-038 Components as generated batched cell ODEs (2026-09-29)
Context: D-017 asks for init-once integrators, per-cell ODEs batched over the cell
dimension, and Metal via DiffEqGPU's `EnsembleGPUKernel`.

Decision: `@components cells(k) name = sys` takes an MTK `System`. At `mtkcompile`:
- The system is `mtkcompile`d once.
- Its unknowns become cell variables (`name₊x`) and its parameters become model
  parameters (`name₊p`). A parameter coupled with `@equations name.p ~ expr` is replaced
  by that cell-scope expression instead.
- Its observed equations are substituted.
- Its explicit ODEs join the model's own cell ODEs, gated by kind.

Advancing the ODEs:
- All cell ODEs advance together per cell in one generated kernel (a `CellPhase`, CPU or
  GPU). Each MCS covers `mcs_duration` with the sweep's `ode_solver`:
  `ExplicitEuler(substeps)` or `RK4(substeps)`.
- The unified kernel is Jacobi: every right-hand side sees the state at the start of the
  step. Before, each cell ODE was its own phase, so later equations saw earlier updates.

Why:
- This is `EnsembleGPUKernel`'s execution model (one fixed-step trajectory per work
  item), produced by our own code generator. It needs no new dependencies (Julia-only,
  small), works on Metal, and fuses with the model's cell state.
- MTK remains the authoring and compilation front end for the component.

Deferred: adaptive or stiff integration, via an optional host `ODEComponent` that keeps
an init-once OrdinaryDiffEq integrator and couples through SII. Also deferred: DAE and
jump components, MethodOfLines components, and output couplings into kind tables.

## D-039 No `compose` for Potts systems; units on DynamicQuantities (2026-09-29)

Amended by D-259: MTK systems compose into a Potts model as components through `Potts.compose` (MTK's `get_parent`), and `extend` became the Potts-owned `Potts.extend`; the D-287 conformance batch later made both methods of MTK's `compose` and `extend`.

Decision: Potts models do not implement MTK's namespacing `compose(sys, subsystems)`.
Composition works in three ways:
- `extend`/`@extend` merges models; this is MTK's `extend`.
- `@components` embeds MTK systems per cell or per model, namespaced as `name₊x` (D-038).
  A component may itself be an MTK `compose`d hierarchy, which is flattened by its own
  `mtkcompile`.
- `lookup` reaches into a built model.

Units use MTK's own mechanism: `VariableUnit` metadata, with DynamicQuantities in a weak
extension. This replaces the Unitful extension named in D-015.

Why:
- A Potts model owns one lattice, one kind list, one sweep and one H. A namespaced
  sub-model would have to share all of them, so "compose" would really be `extend`
  with renamed parameters.
- Every use seen so far (legacy composition tables, Morpheus and CompuCell3D plugins) is
  either an extension of a base model or an intracellular or model-level MTK system,
  and both are covered.
- For units, following MTK means one unit system across Potts and its components.

Revisit if a model needs two copies of the same sub-model with different parameters.
That would be `extend` plus automatic prefixing.

## D-040 LocalMath leaves the monorepo (2026-09-29, maintainer-approved)

Decision: `lib/LocalMath` may be deleted. Nothing in Potts, CorePotts, MakiePotts or
PottsModels depends on it (D-033). Its reserved niche (ordered folds, bounded collections,
keyed reductions) is covered by generated gathers and population folds, atomic `CellReduce`
and cluster trackers, and host phases for the lifecycle, links and compartments.

Why:
- D-033 benchmark: 8.2 s first execution vs 0.16 s, and 1.77 ms vs 0.31 ms warm, for one
  Laplacian stencil.
- Much of its size (about 24.5k source and 15k test lines, 45% of the repo) is exactness
  machinery (receipts, leases, canonical ordering, plan-time admission) that D-029 drops.

Consequences:
- M5.1 (LocalMath slimming) is withdrawn.
- INTERNALS §3 is historical.
- The workspace, CLAUDE.md, the test groups and CI lose `LocalMath`.
- Its git history is preserved in the legacy `LocalMath.jl` repository and in this repo's
  history. If a stage-program runtime is wanted later, revive it there as a standalone
  package, not as a Potts dependency.

## D-041 Populations in energies are snapshots per MCS (2026-09-29, maintainer-approved)

Decision: a population fold inside `@energy` (e.g. `mean(volume for c in cells)`) is
evaluated once per MCS, after the before-MCS updates and just before the sweep (and at
initialization). It is hoisted into a model-scope value and held constant during the sweep. AUTHORING says so. Under this meaning ΔH is exact.

A live, exact variant may come later as an opt-in (AUDIT §1 decision a/b). It would cover
sum-decomposable folds (sum, count, mean): model-scope running totals updated on every
accepted copy, with cell terms expanded algebraically into totals. It would be exact on
`SequentialCPM` and use a colour-lagged total on the checkerboard (D-029). `minimum` and
`maximum` stay snapshot-only.

Why: today's behaviour gives a wrong ΔH and costs O(N) per proposal (A-60). The snapshot is
standard CPM practice, cheaper, and GPU-safe, and it keeps global energy terms.

## D-042 Update blocks follow MTK discrete semantics (2026-09-29, maintainer-approved)

Decision:
- Within one update block, `Pre(x)` is always the value before the block, snapshotted where
  needed.
- A bare `y` on a right-hand side, where `y` is updated in the same block, means y's new
  value.
- The compiler orders the updates by these dependencies across scopes and cadence groups,
  and reports cycles as errors.
- Population folds inside updates become reductions that run before the update reading them.
  They fold old values under `Pre` and new values when written bare.

Why: execution in alphabetical scope order made `Pre(m)` return new values (A-63). In-place
folds raced and compounded (A-62). This keeps chaining, now explicit, and fixes both.

## D-043 `position` is Cartesian; `site` is the lattice site (2026-09-29, maintainer-approved)

Decision:
- `position[k]` is the embedded (Cartesian) coordinate times the spacing. On a square
  lattice with spacing 1 it equals the old values.
- The new name `site` is the current lattice site. It is usable as a gather anchor.
- Domain predicates receive Cartesian coordinates. Raw indices are opt-in.
- `Weighted` weight functions receive embedded offsets.

Why: raw indices are sheared by 60° on hex, and `position` could not be indexed or used as
an anchor (A-02, A-05, A-66).

## D-044 3D hexagonal lattices: prism first, then FCC; HCP deferred (2026-09-29, maintainer-approved)

Decision: `Hexagonal(; stacking = :prism)` in 3D (6 in-plane + 2 axial neighbours) comes
first, then `:fcc` (12 equidistant neighbours).

HCP is deferred. Its layer-parity-dependent offsets don't fit the one-static-relation
design, and it shares FCC's first shell. It may come later as its own geometry type, so
that only HCP models pay for the parity branch.

## D-045 Keep features the audit proposed rejecting (2026-09-29, maintainer-approved)

- **An energy that reads an on-copy-written variable** is scored with the on-copy update
  applied, so ΔH includes it (A-67).
- **`@relations proposal = …`** maps onto the algorithm's proposal (A-41).
- **Extension replacement** is keyed by `(phase, target)`, with a warning when the cadence
  differs. This matches AUTHORING (A-47).
- **Still rejected, each with a pointer to what works:**
  - `rand()` in an `Adaptive` ODE: use a fixed-step solver, or a future SDE option (A-68).
  - `Every(n)` on `@on_copy`: use `when = mcs % n == 0` (A-36).

## Codegen committee (2026-09-29): amendments to D-012, D-014, D-016; D-046, D-047

A maintainer review raised five SciML-alignment items. Three proposers and an adversarial
judge weighed them; scratch evidence is in `/tmp/committee/`, not in the repo.

### D-012 (amended) Parameters

Decision: `PottsParameters` stores parameter values in a `NamedTuple`. It is isbits, values
are converted to the scalar type `T`, and kind tables are `SMatrix`. The generated code reads
parameters by name, which is a constant field index.

SciMLStructures is implemented on the host side:
- **Tunable:** every `T`-valued scalar and kind table, flattened on `canonicalize`.
- **Discrete:** integer, Bool and enum values.
- **Constants:** everything else.

`replace` re-derives parameters defined by expressions and re-checks the tables. Structural
parameters are literals in the generated code; changing them rebuilds the problem.
Flattened tunable storage (a tunable `SVector`) is deferred until a need is measured.

Why:
- Performance is identical either way.
- A raw `replace` on flattened storage would bypass the re-derivation (D-042/A-39) and the
  contact-table symmetry check.
- Names in the type are moot, because every RGF type already carries a per-model id.
- CPM acceptance is discontinuous, so AD gradients through `solve` are essentially zero.
  The payoff is derivative-free fitting and ensemble `replace`.

### D-014 (amended) Codegen mechanism

Decision: Potts owns its lowering from symbolic terms to `Expr` (`src/lower.jl`). It does not
use Symbolics `toexpr`/`build_function`, because it needs:
- `literal_pow` for integer exponents;
- literals in the scalar type `T` (no Float64 on Metal);
- a lazy `ifelse`;
- loops for gathers, folds, history rings and draws;
- its own scope and mode diagnostics.

N-ary `+`/`*` are emitted as left-associated binary calls: Julia varargs above 32 arguments
allocate. The result is bitwise identical, since n-ary `+` is itself a left fold. Functions
are compiled via RuntimeGeneratedFunction plus `drop_expr` in the Potts cache.

There is no general CSE. Lowering reuses the bindings it already has (`k_old`, `k_new`,
per-side loads), and LLVM removes about 85% of the repeated scalar work. A Potts-owned
Expr-level CSE pass that never hoists out of conditionals may come later, if a published
model gains more than 10% from it. SymbolicUtils' CSE is not used: its internals are not
public API, it binds exponent constants, and it hoists work out of a lazy `ifelse`.

`eval_expression`, `eval_module` and a problem-building `expression = Val(true)` are not
supported. `Potts.generated_code(sys; T)` returns every generated Expr. PottsModels
precompiles its models by running a workload (D-047): RGF ids are content hashes, so the
cached code is reused.

### D-016 (amended) Fingerprints

Decision: the fingerprint is a hash of every generated Expr with line numbers stripped
(ΔH, `commit!`, constraint, temperature, total energy, phases, lifecycle), plus the lattice,
spacing, neighbourhood and `T`. It must not depend on the install path. It is valid for the
same Julia version only.

### D-046 Model content in types (scopes the CLAUDE.md rule)

Decision: per-model types are allowed because they are per-model by construction: RGF ids,
the parameter NamedTuple, `SMatrix` sizes and the state NamedTuples (D-013). CorePotts
algorithm, lattice and kernel types must not encode model content. CLAUDE.md's code rule
says so (wording approved by the maintainer, 2026-09-29).

### D-047 Codegen QA and time to first step

Decision: every PottsModels model and test fixture must pass, in Float64 and Float32:
- AllocCheck on the sequential and checkerboard MCS;
- JET on plain functions `eval`'d from `generated_code` (JET cannot see inside RGF bodies,
  so `@test_opt step!` alone is blind to generated code);
- under Float32, no Float64 literal in the generated code and no LLVM `double`.

PottsModels carries a `@compile_workload` (Akeeb, Float32, Sequential and Checkerboard),
which developers can switch off with the PrecompileTools preference. Target: first MCS in
under 15 s from a fresh process for the covered configuration (16.1 s measured before the
workload).

- **Applied (2026-10-06, feat/p6-3b-cold; coordinator-accepted).** The workload exists and is extended beyond Akeeb.
  - **PottsModels.** Every exported constructor runs `mtkcompile`. The published models plus `OpenVTChain` run their first `PottsProblem` and sequential MCS, Akeeb also in Float32 under Sequential and Checkerboard.
  - **Potts.** The workload builds `_PrecompileModel`, which goes through `@potts_model` with a field, a drive, `@after_mcs` and a division, to the first MCS, the paths every user model shares.
  - **Dependencies.** PrecompileTools is a new PottsModels dependency. PottsModels precompiles in about 20 s.
  - **Measured.** `p6_0o_latency.jl 5 10` against the P6.3b merge (ca3b24c3): time to first MCS falls from 9.0–13.5 s to 5.8–5.9 s on every case (ratios 0.44–0.64). Load is +2%, and construct, problem and first MCS drop to 3–10%.
  - **Accepted residual.** warm_mtkcompile reads 1.064 on GG and 1.059 on OpenVT, a 6 μs difference on a 0.1 ms call. Warm paths do not use precompiled code, so it is noise.

## Maintainer approvals (2026-09-29)

- **D-046**: approved, with the CLAUDE.md wording now in place.
- **D-040**: approved. LocalMath is gone from the workspace, the tree, the test groups and
  CLAUDE.md. M5.1 is withdrawn and INTERNALS §3 points here. `reference/` is untouched.
- **Phase 0 local cleanup**: approved (AUTONOMY §4). Pushes, tag pushes included, wait for
  the cut-over checklist (§5). Force pushes stay forbidden (D-025).
- **Akeeb connectivity**: `AkeebInvasion` using `connectivity(...; rule = :merks)` is
  approved as the published model's science. The justification is the legacy parity test
  (`test/parity/akeeb.jl`: every metric agrees under `:merks`).
- **D-041, D-042, D-043, D-044, D-045**: approved as written.
- **D-049 implementation choices** (2026-09-29): approved as reported.
  - Merks uses the one-arc connectivity rule, a hard veto standing in for the paper's
    splitting penalty (E₀ > 2000).
  - Merks keeps these differences: free closed walls (paper J_cB = 100), no dissipation
    threshold E₀, and the fewest stable field substeps instead of 15.
  - Two Graner–Glazier paper observables are re-set on the PRE §II D3 state: partial
    sorting by the dark–medium share, and layer reversal at 4000 MCS.

## D-048 No parity harness against the legacy codebase (2026-09-29, maintainer)

Decision: models are verified by ordinary tests, not by statistical parity with the legacy
implementations. `reference/` (the pinned legacy environment, its samplers and data), the
`Reference` test group and the legacy parity tests are removed. The legacy code stays
reachable through git history and the local `legacy/main` tags. Supersedes D-021 and D-022.

Why: the maintainer's call. Audit group 4 also showed the parity tests were weak evidence:
the legacy fixtures are 8×8 toy configurations in which the tested mechanism barely acts.
Wortel's cells die by MCS 10, and Merks' chemotaxis energy (χ·Δc ≈ 0.08) is negligible
against T = 6. Strong Act effects stay undetectable at 64 seeds even when the cells survive.

What replaces it, per published model:
- the brute-force check that ΔH equals the difference in total energy (already in place);
- independent recomputation of the drives (chemotaxis, Act) and of the effects (on-copy
  writes, phases, field steps, division) against the model's specification;
- the exact transition-matrix oracle on tiny lattices for the generated code;
- invariants: trackers against recounts, connectivity, conservation;
- mechanism tests with negative controls: the mechanism must change the outcome in the
  stated direction, and switching it off must remove the effect;
- generated code equal to the hand-written CorePotts ports (test/ports), and CPU/Metal
  statistical agreement.

The scientific dispute rule becomes: brute-force oracle, then the paper.

## D-049 Paper fidelity of the published models (2026-09-29, maintainer-approved)

The maintainer approved every recommendation of the paper-fidelity round (AUDIT §11, F-1…F-6).
The paper and its reference code define each model (D-048).

- **F-1: models declare their copy neighbourhood.** `@sweep Metropolis(; proposal = …)`
  sets the default for algorithms constructed without one. `GranerGlazier` declares
  `Moore(1)`, as the paper copies from 8 neighbours.
- **F-2: the Graner–Glazier initial state follows PRE §II D3.** Rectangular cells of area
  40 are relaxed as one type (J_ll = 2, J_lM = 8, T = 5, λ = 1) for 400 paper MCS
  (6400 here), then given random types, 32 dark and 32 light.
- **F-3: Merks as in the 2006 paper.**
  - Energies may read `major_length` (4√λ_max of the cell's inertia, Merks Eq. 5), and the
    model has the length constraint `λ_L (major_length − L)²`.
  - It has adhesion `J`, and `c` decays only in the medium.
  - Chemotaxis applies to every copy, as in 2006; the 2008 contact-inhibited
    extensions-only form is kept as an option.
  - The defaults are paper-scale, in lattice units.
- **F-4: WortelAct follows Niculescu et al. 2015 and Artistoo.**
  - The plain geometric mean.
  - The Act term applies to every copy, so retracting active sites is penalised.
  - Every gained site becomes fully active.
  - Connectivity is optional.
  - The defaults are the amoeboid parameter set on a 200² torus. This supersedes the parity
    choices in D-034.
- **F-5: the OpenVT name belongs to the benchmark.**
  - The single-division fixture is renamed `SingleDivisionFixture`.
  - `OpenVTGrowingMonolayer` implements the OpenVT growing monolayer with the Artistoo
    parameter set (A₀ = 25, λ = 20, τ = 84, T = 20, J_cc = J_cM = 20).
  - Cells divide at a deterministic 2A₀ (the spec's baseline), along a random plane.
  - Type-1 contact inhibition is on through β.
- **F-6: `AkeebInvasion` uses `rule = :local`**, exactly CC3D 4.3.1's `Connectivity`. This
  supersedes the parity-based approval of `:merks` (maintainer approvals, item 4).

## D-050 Per-model paper-vs-code decisions for the 12 published models (2026-09-30, maintainer-approved)

Decision: the recommendations in `research/model-specs/README.md` §4.1–§4.12 are the
decided defaults, and each named alternative there ships as a documented variant keyword.
The maintainer replied "approve all" in the models-and-publications session, which relayed
the approval here; the README header records it. Items blocked on an author question (§5)
keep the recommended default until the author answers.

Heuristic: default to whatever produced the published figures (usually the released code),
and ship the other reading as a variant. Every default appears in the tutorial's deviations
table.

This reopens and supersedes these parts of D-049 (F-3) for Merks:
- M1: separate 2006 and 2008 parameter sets instead of today's mixed defaults (resolves
  AUDIT P-14);
- M2: 2006 target length 50 px, with 60 px as a variant;
- M3: a soft connectivity penalty E₀ = 5000 on ring-breaking copies of the losing cell
  (once a soft-constraint feature exists), with the hard one-arc veto as a variant;
- M4: a frozen border with J_cB = 100 instead of free walls;
- M5: the paper's field schedule (15 FTCS substeps of Δt = 2 s before the sweep, absorbing
  c = 0 ring) instead of the fewest stable substeps;
- M7: real χ(c,c) and χ(c,M) parameters with an extension/retraction mode switch, which
  replaces `contact_inhibited` and removes the model-named `extension_only` (AUDIT P-15).

It also changes the Akeeb default μ from 30 to 24 (A5).

Status: implementation pending. The feature roadmap that these decisions need (the G1–G21
list and build order in the README) is under review first, so that every model is composed
only from general public primitives.

## D-051 Feature roadmap review: maintainer answers (2026-09-30)

Amended by D-332 (item 5: no sequential-only exceptions; one model path under every algorithm, exact under `SequentialCPM` and `CheckerboardCPM(reads = :exact)`). Amended by D-257 (item 7), D-323 and D-324: a coarse field folds every fine read by its block mean, a mask on a coarse grid blends by its masked fraction, and only the domain folds by Majority.

Answers to `research/feature-roadmap-review.md` §7 questions 11, 1, 4, 5, 2 and 12, in
that order below. Questions 3 (Hastings correction for non-symmetric proposal laws) and
6–10 are open. The rest of the review (R0–R16) remains a proposal until each step is taken
up.

1. **Guardrails and R0 renames: adopt now.** Guardrails (a)–(e) go into the test suite,
   together with the family-general replacements for `rule = :merks`, `extension_only` and
   the Act helpers (review §2).
2. **Fractional MCS: allowed.** This amends D-031's "1 MCS = N attempts".
   - An MCS may be declared as a fraction of N attempts, for Jiang 2005's ¼-MCS sweeps.
   - It must cost nothing when unused: the whole-MCS path compiles to exactly today's
     loops, with no extra branch or allocation.
   - It must be easy to author: one keyword on the sweep.
3. **Zajac: build the exact per-copy form** (interface pair trackers with exact ΔH) as the
   reference. The lagged director is a variant.
4. **Coarse field grids: build them.** Fields may live on their own grid, coarser than
   the cell lattice, with restriction and prolongation.
5. **Global connectivity is allowed on the checkerboard.** Most, if not all, features must
   work across both algorithms (sequential and checkerboard). A feature that cannot needs
   an explicit exception here.
6. **Analysis.**
   - A separate composable analysis package only if it has real merit as a reusable
     library.
   - Otherwise analysis lives as clean, readable, teachable Julia in Potts.jl's docs and
     tutorials.
   - Prefer MTK's own path where it is performant: `@observed` quantities evaluated through
     SymbolicIndexingInterface on solutions.
   - Else use the most Julian, teachable code.

## D-052 Acceptance for non-symmetric proposal laws (2026-09-30, maintainer-approved)

Amended by D-358 (2026-11-28): built. `UnlikeNeighbor` and `MetropolisHastings` exist; the measured deviation of plain `Metropolis()` is in D-358.

Answers `research/feature-roadmap-review.md` §7 question 3. The maintainer approved it in
the models-and-publications session, which relayed it here.

- **Default: plain Metropolis on the model's proposal law, with no correction.** All
  reproduction tutorials use it.
  - The standard neighbour-copy proposal is itself non-symmetric: forward ∝ n_{s′}(i),
    reverse ∝ n_s(i).
  - The published models are kinetic (MCS = time), so a correction would change their
    kinetics.
  - Most of the 12 models carry active drives that break detailed balance anyway.
- **Opt-in Hastings correction as an acceptance type** (algorithm-level, SciML
  problem/solver separation): `acceptance = Metropolis()` (default) or
  `MetropolisHastings()`.
  - Each R10 proposal law defines `proposal_ratio(law, state, move)`. For the standard law
    it is a local neighbour-count ratio.
  - It must cost nothing when unused (the same criterion as D-051 item 2) and work on
    sequential and checkerboard sweeps (D-051 item 5); the ratio is local.
- **Validation:** a known-answer test against the exact Boltzmann distribution, by
  enumeration on a tiny lattice with a pure-energy model. `MetropolisHastings()` must
  reproduce it, and the measurable deviation of plain `Metropolis()` is documented.
- **Timing:** built with R10 (proposal laws), not before.

## D-053 Remaining review answers and agent-driven development (2026-09-30, maintainer)

Item 7 was replaced by D-065 Q7, which D-332 amends in turn (exact again under `CheckerboardCPM(reads = :exact)` for models with compiler-emitted read sets).

**Review questions 6–10** (`research/feature-roadmap-review.md` §7): the reviewers'
recommendations are adopted.
- **6. Liveness.** Explicit cell liveness (`alive`, separate from `volume > 0`) is a new
  decision that amends D-035 (id reuse picks dead ids) and D-037 (dead cells contribute no
  energy; empty live cells keep E(volume = 0)).
- **7. Claims.** Cell references widen checkerboard claim sets automatically. Sequential is
  the reference for reference-reading energies, and checkerboard must still be exact under
  the widened claims (D-051 item 5).
- **8. Uptake.** The uptake/secretion operator split runs once per MCS: exactly
  conservative, lagging within the MCS.
- **9. Boolean networks** are MTK discrete-time (clocked, `Shift`) components, per the
  SciML-first rule. A helper that expands a truth table into one is sugar.
- **10. Float32 moments.** On Metal, Float32 moment after-values must agree with the CPU
  statistically (D-029), not bitwise.

**Development mode** (AUTONOMY §7):
- One coordinator session runs a self-paced loop over the ROADMAP Phase 6 queue.
- Implementer agents work in separate git worktrees, two or three at a time. Suites that
  use the GPU run one at a time.
- A separate reviewer agent with a fresh context must approve every diff before it merges
  locally into `monorepo`.
- **Checkpoints:** the maintainer is asked only for the AUTONOMY §3 escalations, a science
  question that no oracle or spec settles, and at the end of each phase.
- **Mandatory safeguards:**
  - acceptance tests are frozen before implementation;
  - a performance gate against a stored baseline;
  - the adversarial reviewer.

## D-054 P6.0a acceptance fixture: free-cell division threshold (2026-09-30, coordinator)

The frozen P6.0a test (`acceptance/p6_0a_division_kinds.jl`) gated free-cell division on
`volume >= 20`. With V₀ = 25, λ = 1, J(free, medium) = 16 and T = 10, a corner copy into
the medium gains about 32 in contact energy for 1 in volume energy. The free cells
therefore shrink to 19–21 by the time the rule first runs, which is after the sweep of
MCS 2. Only some of them divided: 3 of 3 stayed whole on checkerboard, 1 of 3 on
sequential.

This was a mistake in the fixture, not in the implementation and not a science question.
The threshold is now `volume >= 12`. With that change the implementation (`beba0a5`)
passes all 15 checks on both algorithms, and the unchanged tree still fails on the old
"either cells or clusters" error.

The rule for fixtures: a frozen test's division or transition trigger must hold with
margin in the state the rule actually sees. This is the post-sweep state (AUTHORING
§12.7), not the initial state.

## D-055 Cell and cluster division per rule domain (2026-09-30, P6.0a; amends D-036)

1. Each `@divide` rule divides by its own domain, all in one lifecycle pass:
   - `cells(k…)` divides the cell alone;
   - `clusters(k…)` divides the whole cluster of a root of kind k.
2. A kind may be divided by only one domain. Naming it in both a `cells(…)` and a
   `clusters(…)` rule, including the bare forms, is an `ArgumentError` at `mtkcompile`,
   and the message names the kind.
3. A cell divided alone behaves as follows:
   - A member of a multi-cell cluster divides alone, and its daughter joins the parent's
     cluster (for example a nucleus dividing inside its cytoplasm).
   - A lone cell's daughter is a lone cell. Before this, the daughter joined the parent,
     which made a 2-cell cluster.
   - "Lone" is decided by the members alive at planning time. A cytoplasm whose nucleus
     has died therefore divides into two clusters (reviewer's note).
   - Cluster membership is runtime data, so the choice could not be a compile-time error.
4. A dividing cluster takes precedence over its members' own cell divisions in the same
   MCS.
   - Clusters get daughter ids first, in root order, then cells.
   - When capacity cannot fit a cluster, only the root's event is deferred. Its members'
     own `EVENT_DIVIDE` may then use the remaining slots.
5. CorePotts: `EVENT_DIVIDE_CLUSTER` plus the `Lifecycle` keywords `cluster_normal` and
   `cluster_divide!` replace `Lifecycle(; clusters = true)`, which is removed. One
   representation, not a flag and an event code.
6. Division planes: the rules within one domain share one plane, and the two domains may
   differ.

## D-056 The random-box layout is `Scattered`, not `Scatter` (2026-09-30, coordinator; P6.1a)

- **The clash.** Makie exports a `Scatter` plot type. With `using Potts, CairoMakie`, as
  every reproduction tutorial does, a bare `Scatter` is ambiguous and so undefined.
- **The decision.** The layout is `Scattered(n, size; region, kinds, seed, gap)`, a noun
  that parallels `Tiling`. The frozen P6.1a test is amended to match; nothing else in it
  changes.
- **The rule for future public names:** check them against the exports of Makie,
  SciMLBase, ModelingToolkit and Graphs before a surface is frozen.

## D-057 Layout library: values, one extension method, and lattice-aware semantics (2026-09-30, P6.1a)

- **Layouts are host-side values.** Each is a subtype of `AbstractLayout` with one
  method, `paint!(σ, kinds, l, lat::LatticeSpec)`. The method sees the current `σ`, so
  `InsertUntil`, "avoid existing cells" and splits fit as one method each.
- **Public extension API:** `paint!`, `LatticeSpec` and `core_lattice`, together with the
  CorePotts public names `shift`, `relation` and `embed`.
- **`layout(l, x)`** returns `[ownership => σ, kind => kinds]`. `x` may be one of:
  - dims, meaning a closed square lattice with Moore(1);
  - a CorePotts `Lattice`, assumed Moore(1);
  - a `LatticeSpec`, a `PottsSystem` or a `CompiledPottsSystem`.

  Pass the system for hexagonal, periodic, domain or non-Moore lattices. Coordinates are
  lattice indices, axial on hex.
- **Randomness.** Every random layout owns its seed (`StableRNG`, `UInt64`), so adding a
  layer never changes another layer's draws. StableRNGs is a Potts dependency.
- **`overlay(layers...)`:**
  - later layers overwrite earlier ones, and ids follow layer order;
  - fully covered cells are dropped and the rest renumbered;
  - a cell left disconnected under the lattice neighbourhood gets a `@warn`, from a check
    that is linear in the lattice size.
- **`Scattered`:**
  - the gap is Chebyshev, measured both ways round periodic axes;
  - boxes stay inside the region;
  - an area bound gives an early error;
  - random sequential placement can jam near half of the densest packing, so a feasible
    dense request can throw.
- **`Tiling`** drops trailing boxes that would come closer than `spacing` to the first box
  through a wrap.
- **`Frame`** walls only closed axes, so on (Periodic, Closed) it is one frozen cell made
  of two walls. It throws when every axis is periodic.

## D-058 Several relationships per model; shared read claims on checkerboard (2026-09-30, P6.0b; amends D-036)

1. **Relationships.** A model may declare several named `@relationship`s. Each has its own
   adjacency (`links__<name>`), capacity, edge variables, `edges(name)` terms and
   `@link`/`@unlink` rules, and initial pairs are given per name (`:bond => [(1, 2)]`).
   - Edge variables are scoped by relationship, as in `rest(bond)`.
   - An unscoped `x(edge)` binds to the declaring body's only relationship when that body
     is built, before `@extend` merges. It remains an "ambiguous" error only in a single
     body that has several relationships.
   - An edge term or rule reads only its own relationship's edge variables.
   - A relationship may not be named after a scope.
   - Payload values in empty link slots are unspecified: `add_link!` zeroes the payloads it
     is not given.
2. **Claims** (amends D-036's exclusive `link_claims`). `CPMFunction(…; reads)` declares
   cells that a copy reads but does not write. Link partners of relationships with edge
   energies are reads.
   - Each accepted copy raises `claim` on every cell it touches (old, new, claims and
     reads) and `wclaim` on the cells it writes.
   - It commits only if it holds the top `claim` on every cell it writes, and no
     higher-priority copy writes a cell it reads (`wclaim ≤ own priority`).
   - **Exact:** no committed copy's ΔH saw a cell that another committed copy changed. A
     reviewer brute force of 200k trials found no violations, and the tests kill five
     kernel mutations.
   - Readers share. Exclusive partner claims serialised linked chains and slowed
     relaxation: bond distance at 1000 MCS was 15.2, against 13.5 with shared reads and
     11.9 sequential. Equilibria agree within error (16 seeds × 10k MCS).
   - Sequential ignores claims, as before.
   - Models without reads keep the old kernel path, via a type-level switch.
3. **Storage.** Link columns stay flat in `st.cell`, so capacity growth, division,
   checkpoints and device adapt keep iterating flat arrays. Generated code builds a
   zero-cost NamedTuple store view per relationship.
4. **Zero cost when switched off (P6.0b3).** A feature that is off must pass `nothing` to
   device kernels, not a placeholder array. Two dead length-1 buffer arguments cost 3 % on
   Metal, even though the kernel bodies were identical. The A/B against 5258ab9 now gives
   akeeb 0.993, openvt 0.996 and merks 1.001.


## D-059 papers.jl anneals each Graner–Glazier regime under its own Hamiltonian (2026-09-30, coordinator; P6.1b2)

- **The bias.** The frozen `papers.jl` measured every regime on a copy annealed at T = 0
  under the default sorting J. The partial-sorting, checkerboard and reversed-layer runs
  were therefore annealed under a Hamiltonian that was not theirs. The P6.0h reviewer
  measured a bias of 0.005–0.01 toward the effect being tested.
- **The fix.** `anneal(σ, pars)` takes the run's own parameters, with T overridden to 0, as
  PRE §II D2 describes. The measurement helpers pass `pars` through.
- **The check.** All 12 GG checks still pass.

## D-060 P6.1b2 acceptance fixture: a variable shadowed `Base.all` (2026-09-30, coordinator)

- **The bug.** In the frozen `acceptance/p6_1b2_gg_aggregate.jl`, `unlike = all = 0` made
  `all` a local of the testset body. That shadowed `Base.all`, so the file's first `@test`
  threw an UndefVarError on every implementation.
- **The fix.** The variable is renamed `nall`. No target or tolerance changes.
- **The lesson.** Before freezing, the coordinator runs the test file against a stub of
  the API it names, not only against the unchanged tree (where it errors at the first
  undefined name). This catches errors in the fixture itself. AUTONOMY §7.2 is extended to
  require it.

## D-061 Contact energies read site values: `x` and `x′` (2026-09-30, P6.0e)

1. **Naming.** In a `contacts`/`contacts(relation)` term, a bare site or field variable `x`
   means `x[site]`, and `x′` means `x[site′]`.
   - `@variables` binds `x′` for every site or field variable, and `@extend` binds it next
     to every bound site or field name. `lookup(sys, :x′)` resolves it.
   - `_symmetrize` mirrors `site ↔ site′`.
   - `x′` exists only in contact terms. The name is reserved: declaring a quantity named
     `x′` alongside a site or field `x` is an error, in a model body or through `@extend`.
2. **On-copy writes (extends D-045).** A contact pair that includes the target reads the
   value written at the target on copy.
   - `clear_on_ownership_change` counts as an on-copy write for every energy, contact and
     site terms alike, so ΔH uses the default at the target.
   - An on-copy write at the source is rejected for any energy that reads the variable.
3. **Population folds** inside contact terms are neither placed at the pair nor mirrored.
4. **Claims.** Reading `x` at `s′` stays within the contact radius, on sites whose `σ` the
   pair already reads, so no new checkerboard claims are needed. The reviewer confirmed
   this empirically on square, hex and Metal.
5. **Also fixed:** a model with two site terms broke ΔH, because the site-term loop
   reassigned `after`.

## D-062 Frame on a domain lattice (2026-09-30, P6.1a2; addendum to D-057)

On a lattice with a domain mask, `Frame(kind; width)` owns every in-domain site within
Chebyshev distance `width`, in index space and through the wrap on periodic axes, of an
out-of-domain site or a closed lattice edge. A domain frame that would be empty throws
"the domain has no boundary".

- **Why Chebyshev.** It reduces exactly to the unmasked rule, and it equals Moore(1) graph
  distance on square lattices.
- **Hex.** Chebyshev is conservative there: Hex(1) ⊂ Moore(1), so the ring always seals.
  - The reviewer checked it against an independent BFS oracle: 400 trials, 0 mismatches.
  - It is also tested on a concave hex domain and on 40 random 3D masks.

## D-063 Paper-size Graner–Glazier start: a centroidal Voronoi disk without relaxation (2026-09-30, P6.1b2)

- **The generator.** `graner_glazier_aggregate(n; seed)` is `VoronoiBall`: a centroidal
  Voronoi disk of area 40n with 30 Lloyd iterations.
  - Kinds are exactly equal (±1) and randomly placed, which spec 09 §8.4 A-GG5 allows.
  - There is no Potts relaxation. The reviewer measured heterotypic fractions within 0.005
    of a paper-relaxed start at 1, 10 and 100 paper MCS (6 seeds).
  - The area spread is SD 7.6, against 1.6 relaxed. This is stated in the docstring.
- **Connectivity.** `VoronoiBall` cells are connected under the geometry's nearest-neighbour
  steps, derived from `embed`. That is stricter than the lattice neighbourhood.
  - Stray pieces join the neighbouring cell whose largest piece they touch most.
  - A cell's largest piece never moves, so no cell vanishes.
- **Reproducibility.** Each FULL replicate of reproduction 09 draws its own aggregate
  (`seed = replica`).


## D-064 ExplicitImports in every package; Potts keeps the bare `using CorePotts` (2026-09-30, P6.0j)

- **Checks.** The QA of Potts, CorePotts and MakiePotts runs five ExplicitImports checks:
  no implicit imports, explicit imports are public, no stale explicit imports, qualified
  accesses go through owners, and qualified accesses are public.
  - The first four are the acceptance checks. The public-access check runs with a reviewed
    allowlist, and every allowlist entry is commented.
  - The Potts QA loads DynamicQuantities, so `PottsDynamicQuantitiesExt` is always checked.
- **The bare `using CorePotts`.** Potts keeps it, because the loop over `names(CorePotts)`
  re-exports each name, and every name must resolve inside Potts.
  - Every CorePotts name that Potts itself uses is also imported explicitly.
  - The reviewer checked that removing one from the explicit list fails
    `check_no_implicit_imports`, so the bare `using` hides nothing.
- **Owners.** Qualified accesses go through the modules that own the names:
  `SymbolicIndexingInterface.getname`, `Symbolics.rename`, and `TermInterface.maketerm` and
  `TermInterface.metadata`.
  - Each is the same function object as the old path, so behaviour is unchanged.
  - TermInterface is a weakdep and a second trigger of `PottsDynamicQuantitiesExt`. It is
    always loaded through SymbolicUtils, so the extension loads with DynamicQuantities alone.
- **Allowlists match names, not modules.** A future non-public `Foo.zeros` would pass
  silently. Reviewers check new entries by hand.
- **Deferred.** Declaring CorePotts's hooks `public` would shrink the Potts allowlist. It
  is not done yet.

## D-065 Maintainer answers to review questions 6–10 (2026-09-30, maintainer; amends D-053 items 6, 7 and 9)

The maintainer gave these answers in the coordinator session on 2026-09-30. They replace
D-053 items 6–10 where the two differ.

- **Q7, cell references and claim sets: approved, and relaxed.**
  - (Amended by D-332: exact again under `CheckerboardCPM(reads = :exact)`, for models with compiler-emitted read sets.)
  - Sequential is the reference for every energy that reads a cell reference.
  - The checkerboard sweep is validated **statistically** against sequential, as for Y2.
    This replaces D-053 item 7's requirement that the checkerboard stay exact under
    widened claims. Widened claims remain the implementation route, but exactness is no
    longer an acceptance criterion.
- **Q8, uptake split: approved.** The split runs once per MCS (D-053 item 8, unchanged).
- **Q10, Float32 moments on Metal: approved.** Statistical agreement with Float64 (D-029;
  D-053 item 10, unchanged).
- **Q9, Boolean networks: MTK, with no Potts helper.**
  - Boolean and discrete networks are MTK discrete-time (clocked, `Shift`) components,
    extending D-038, with a well-tested lowering into the per-cell phases.
  - **No Potts truth-table expansion helper is built**, which withdraws the "sugar" clause
    of D-053 item 9.
  - Where MTK's discrete support is not usable yet, record the gap and the workaround in
    DECISIONS. Do not design around a Potts-only representation.
- **Q6, explicit liveness: follow standard CPM behaviour, where performance allows.**
  - First survey CompuCell3D, Morpheus and Artistoo: when a cell counts as dead (zero
    volume, explicit removal), whether ids are reused, and how dead cells are excluded from
    energies and populations. The survey is `research/liveness-survey.md` (P6.5a0).
  - Then adopt that behaviour as a new decision that amends D-035 and D-037 and says
    exactly what changes. It replaces the specific semantics of D-053 item 6.
  - Keep our faster mechanism wherever the standard behaviour would cost measurable
    warm-MCS time or allocations, as measured by the performance gate. Record each such
    deviation.
- **Author letters:** the maintainer authorised fetching every openly available source
  on the pre-send checklist from legitimate public sources, with no paywall
  circumvention. The resolved HOLD questions are then dropped or narrowed (P6.0i2). The
  maintainer still sends the letters personally.

## D-067 C7 and X5 changed on new source evidence (2026-09-30, maintainer approved)

Amended by D-327: the C7 drive default is Eq 7 as printed (extension only), under the paper-over-code rule of 2026-10-09; the code's both-directions form is the `drive = :extension_retraction` option of `FortunaMigration`.

The P6.0i2 pre-send checks read sources that were not available when the §4 decisions were
approved. The maintainer approved both changes in the coordinator session on 2026-09-30
("theyre approved").
- **C7, chemotaxis direction (14a, 14c).** Follow the code: the term applies to both
  extension (FRONT → Medium) and retraction (Medium → FRONT), with the same formula.
  - Evidence: CC3D's default `merks` chemotaxis algorithm is used by both codes, which set
    no `<Algorithm>`. See CC3D 3.6.2 and 3.7.9 `ChemotaxisPlugin.cpp`, spec 14 §2.9.4.
    14c runs on CC3D 4.2.3, which was not checked but is very likely the same.
  - The paper's extension-only Eq 7 is a variant.
  - Previously: Eq 7, FRONT → Medium only.
  - The authors are still asked about it (the de Almeida letter, as a provenance question).
- **X5, HMR core model (08 FBCA).** The published Di Filippo 2016 supplementary `mmc1.xls`
  is the default, flagged. It has 274 reactions (272 without `biomass_synthesis` and
  `Ex_biomass[s]`) and 252 metabolites, against the papers' 272 × 240.
  - The authors are asked how they counted.
  - Previously: blocking until obtained.
- **Author-question letters.** They are local, untracked files (`.gitignore`), per the
  maintainer's decision relayed verbatim by the models-and-publications session: "leave
  them as uncommitted references in the local repo". The maintainer chose untrack over
  rewriting history. Commit 6ec712a still contains batch 1.

## D-066 Cell liveness is the standard CPM one: alive ⇔ owns a site (2026-09-30, P6.5a; maintainer signed off 2026-09-30 on X2 and on dropping retain_empty; amends D-035, D-037; replaces D-053 item 6's semantics)

Survey: `research/liveness-survey.md` (CompuCell3D 3.7.9/4.9, Morpheus 2.4.1, Artistoo).
D-065 Q6 authorises adopting the standard behaviour and keeping our faster mechanism
where the standard costs measurable warm-MCS time or allocations. The maintainer confirms
only the **need-based** items: X2, and dropping D-053 item 6's `retain_empty`/explicit
liveness.

Standard: a cell dies at once when it loses its last site or is removed; a dead cell
leaves every energy, population, iteration, link and plot; the last-site copy pays the
full volume ΔH; there is no "dead but present" state.

1. **Alive** ⇔ the cell owns at least one site: `alive(c) ≡ volume[c] > 0`. `alive` is a
   read-only built-in.
   - **Birth** happens in one of three ways:
     - the initial state;
     - a division daughter that receives at least one site;
     - `@create`/`@convert` (R8), which allocate and paint in one host routine.
     A daughter or created cell that receives no site is not born, and its slot stays
     free.
   - **Death** happens when a copy takes the last site (at once); when a lifecycle rule
     removes the cell (its sites go to medium or to `ref`); or when a conversion takes its
     last site. Death is terminal for (slot, generation).
   - There is no dying state and no empty-but-alive state. Morpheus-style shrinkage is a
     `@transition` to a kind with V₀ = 0 plus `@remove … when volume <= n`.
   - D-053 item 6's `retain_empty`/explicit liveness is dropped (need-based: no model
     needs it, and it would change Fortuna's results; survey §5).
2. **Deviations** (survey §4.1):

   | # | Standard | Ours | Kind | Reason |
   |---|---|---|---|---|
   | X1 | Monotone ids | Slot reuse + `generation`; monotone `birth` shown to users | Performance, measured | A dead slot costs ≈ 3.0 ns/MCS (checkerboard), ≈ 1 ns (sequential). Akeeb at 16× capacity: +16.3 % / +5 %. Every capacity growth allocates in a warm MCS |
   | X2 | Unpainted live cells (created cells, empty division children) | None: created and divided cells must receive a site to be born | Need-based, unmeasured; **signed off by the maintainer 2026-09-30** | Keeps liveness = site ownership, with no flag or emptiness checks. The only reference-model occurrence is Akeeb's seeding artefact |
   | X3 | Links dropped at the killing copy (CC3D FPP) | Dropped at the next boundary; dead partner skipped meanwhile | Performance, unmeasured | A drop in the sweep is a hot-loop write that races on the checkerboard. No energy effect |

   The total-H convention (item 4) is not a deviation: no tool has a total H.
3. **Ids (amends D-035).**
   - **Slots.** Reused lowest-first, with `generation` incremented. A slot is free when:
     - it is not alive;
     - it had no event this MCS;
     - it is not the root of a cluster with alive members (as now).
   - **`id`** in model expressions stays **the slot**: the `:cell` index sort, so `x[id]`,
     the cluster env's `:id => r`, and `cluster == id` are unchanged.
   - **`birth`** is a separate read-only built-in: a monotone, never-reused Int32 serial.
     - Its counter `next_birth` is stored in the state and checkpointed. It is not max+1,
       which would reissue a dead cell's serial.
     - Initial cells get 1:n.
     - The allocator (lifecycle plan and R8 routine) assigns `next_birth` and increments
       it.
     - `birth` is excluded from the daughter column copy (`lifecycle.jl:336-339`, like
       `generation`).
     - `with_capacity` grows it (new slots 0).
     - Models without births have no column (`birth ≡ slot`).
   - **User-visible outputs map slot → `birth`:**
     - observables and SII `id`;
     - `cluster`, as `birth[root]`;
     - plots and id-based tracking;
     - PIFF export (`write_piff(…; ids = birth)`).
   - **Saved solutions** store σ with slot ids and save the `birth` column alongside it
     (4 × capacity bytes per save, no per-site work). The σ → birth map is applied lazily
     on read, at O(sites) per accessed frame.
4. **Energies (amends D-037).**
   - ΔH is unchanged. The last-site copy pays the full cell-term change to the empty state.
   - `total_energy` sums:
     - cell terms over alive cells;
     - cluster terms over roots `r` (`cluster[r] == r`) of clusters with at least one
       alive member (a copy-killed root still names its cluster until `_fix_clusters!`);
     - edge terms over links whose two ends are both alive.
     A dead cell contributes nothing.
   - **Self-check**, for a copy whose old owner `o` it kills:

         ΔE(copy) == H(after) − H(before) + E_cell(o, empty state)
                     [+ E_cluster(cluster[o], empty state), if that cluster has no alive member left]
                     + Σ_{n linked to o} E_edge(o, n; d(centroid_o before the copy, centroid_n after the copy))

     - "Empty state" is o's tracked quantities after the copy (volume 0, surface 0, …).
     - The edge credit exists because `centroid_shift` returns 0 for a cell going to V = 0
       (`geometry.jl:146`). `link_delta` therefore leaves o's edges at o's pre-copy
       centroid, while H(after) drops them.
     - The check stays exact.
5. **Folds, geometry, contacts, links, references.**
   - Folds, counts, cell ODEs and updates, triggers, observables and plots range over
     alive cells (unchanged: `volume > 0`).
   - Centroid, position, shape and `major_length` are 0 for dead slots (unchanged).
   - The contact graph is built from σ.
   - **References** are cell variables of a declared reference type (e.g. `partner::CellRef`
     in `@variables`), so the allocator can find them.
     - Daughters copy reference variables like every other cell variable. A `divide!` rule
       may reset them.
     - Dereferencing a dead referent reads as `ref = 0`: kind 0 (medium), volume 0, cell
       variables at their defaults. It costs one `volume[ref]` load and a select, in
       reference-reading code only.
     - So `J[kind, kind[partner]]` silently uses the medium row once the partner is dead.
       Guard with `alive(partner)` where that matters.
   - **Links:** `link_delta` and `total_energy` skip a partner with `volume == 0`. This
     reuses `centroid`'s load and fixes the NaN freeze (P6.0l).
   - **Boundaries.** Dead cells' links are dropped, references to them are reset to 0, and
     dead roots are released:
     - (a) in the lifecycle plan of an event MCS;
     - (b) in R8's shared `@create`/`@convert`/`@retire` host routine (it runs every MCS
       in 14a);
     both before any id is allocated, so a reference never aliases a new cell;
     - (c) at the start of each `@link`/`@unlink` host phase, before links are created,
       so a stale degree or `linked` never blocks creation.
     A relationship with none of these never creates links; the skip suffices there.
6. **`no_extinction`** stays opt-in (D-037; CC3D and Artistoo). Morpheus's always-on veto
   would break the Graner–Glazier λ scan.
   - `no_extinction(k…)` forbids a copy that takes the last site of a cell of kinds k…
     (default: all cell kinds), i.e. `old == 0 || volume[old] > 1 || kind[old] ∉ K`.
   - Used by 10 and 13; offered to 05 and 07 (matrix, fluid); added by Morpheus ports.
   - AUTHORING §5 is corrected.
7. **Reproductions** (survey §5):
   - 14a: FRONT is created by `@convert` and dies when it empties, losing its target as in
     CC3D. The port counts FRONT deaths.
   - 14c: a LAMEL death ends the run.
   - 06: the first dying cell transitions into the necrotic-core kind.
   - 13: `no_extinction` on segments.
   - Spec edits: survey §5.

Why: the standard behaviours are already ours (immediate death, full ΔH, exclusion
through `volume > 0`) or free (the `link_delta` skip, `birth`, host-side cleanup). The one
measurably costly standard, monotone slots, is kept only in its user-visible form.


**Sign-off.** The maintainer approved both need-based items in the coordinator session on 2026-09-30: X2 (a cell must receive a site to be born) and dropping D-053 item 6's `retain_empty` and explicit liveness. The fallback `retain_empty` design stays in `research/liveness-survey.md` §6.2. Akeeb's seeding (V-A1) is handed to the P6.2b V-target audit.

## D-068 Akeeb seeding emulates the authors' CC3D code (2026-09-30, maintainer MD-1)

**Source.** The maintainer's answer, relayed verbatim by the models-and-publications
session from its spec 10 pre-freeze audit.
- The question was: "Akeeb's published runs started with ~382 real leaders + ~8 empty
  'ghost' cells; which should our default reproduce?"
- The answer was "Emulate authors (Recommended)", with this option text: "Default: count a
  missed draw toward the 390 quota without creating a cell (zero cost) — exactly what
  produced the published data. Keep today's retry (390 real leaders) as a variant keyword.
  Also fix the frozen test's issues the audit found (±50 divisions ≈ 4% false-fail; sim
  helper defaulting to μ=30)."

**Evidence.**
- In the authors' code, `CCIecmSteppables.py:68` calls `new_cell` on every draw, `:73–74`
  paint only on a follower pixel, and `:75` recomputes the ratio after a hit.
- A seeding-only simulation (20k repetitions) gives 7.9 ± 2.8 empty and 382.1 ± 2.7 painted
  leaders. The inventory is 390 in 96.1 % of repetitions.

**Decision.**
- `akeeb_state` by default counts a missed draw toward the leader quota without creating a
  cell. Under D-066 X2 a ghost is never alive, so it is not allocated at all.
- Today's retry, which gives exactly 390 painted leaders, stays as a variant keyword.
- The frozen `lib/PottsModels/test/papers.jl` Akeeb testset is edited under this entry:
  - the ±50-division tolerance, which fails falsely about 4 % of the time, is replaced by
    a band derived from the ensemble;
  - the sim helper's default μ becomes 24 (D-050 A5).
- The performance-gate Akeeb case is re-baselined in the same change.

## D-069 Finger detection: port SciPy 1.7 `find_peaks` from source, with no SciPy download (2026-09-30, maintainer)

**Source.** The maintainer's answer, relayed verbatim by the models-and-publications
session.
- The question was: "How should we get reference outputs [for SciPy 1.7 find_peaks]?"
- The answer was "No download: port from source", with this option text: "Port find_peaks
  from SciPy's BSD-licensed source and test against hand-built cases with known answers.
  No external download, but no independent oracle for exactness."

**Decision.**
- Port `scipy.signal.find_peaks` v1.7.x to Julia, reading SciPy's source as text, which is
  not an installation. The port covers:
  - `_local_maxima_1d`, with plateau midpoints;
  - `_select_by_peak_distance`, including its priority order;
  - `_peak_prominences` and `_peak_widths` with `wlen = nothing`;
  - the filter order distance → prominence → width.
- Carry the BSD-3 notice and attribution in the file.
- Then the authors' merge step: keep a peak only if it is more than 15 samples from the
  last kept one (spec 10 §5.3.3).
- **Tests.** Hand-built profiles with analytically known answers:
  - plateaus of even and odd width;
  - equal-height ties under the distance filter;
  - edge samples, which are never peaks;
  - prominence bases with nested peaks;
  - widths at `rel_height = 0.5` with interpolation;
  - the merge rule.
- **Consistency check.** On the authors' released sample data, where the CSVs allow it
  (spec 10 §5.3.4), our metric reproduces their per-run finger counts.
- There is no independent oracle for exactness. That is accepted.

## D-070 Per-rule `Every(n)`; the firing rule alone writes daughter state (2026-09-30, P6.0f)

- **Cadence.** Each lifecycle or link rule has its own cadence, given positionally as
  `Every(n)` or as `every = n`.
  - A rule fires when `mcs % n == 0`. MCS are numbered from 0 and are absolute under
    `remake`, as for `Every` on updates.
  - `Lifecycle.every` is the gcd of the rules' cadences, so the whole lifecycle pass is
    skipped on the other MCS.
  - Only a rule whose cadence differs from the gcd gets a `mcs % n == 0` gate, and its
    daughter state rules get the same gate. `Every(1)`, or a cadence shared by all rules,
    generates no gate.
  - `@link`/`@unlink` now accept a positional `Every(n)`, which they used to drop silently.
- **Several rules for one cell.** When division rules in one domain share a kind, rules
  are tried in model order, a base's before an extension's. The first rule whose
  cadence, kinds and `when` all hold divides the cell, and only its daughter state rules
  run.
  - CorePotts carries the firing rule's index in the event (`Lifecycle(…; rules = true)`,
    `ruled_event`: the event in the low byte, the index above it).
  - Only models with overlapping rules generate this. The others generate the same code
    as before; the reviewer compared canonicalised text for 6 models.
- **`extend`.** Division rules accumulate and are not replaced by target as updates are
  (D-045). An overlapping rule at a different cadence gives a warning, and both rules
  apply.
- **Deferred.**
  - The rule-carrying host plan allocates three temporaries per event MCS. Masking in
    place would avoid them. This is not a warm path.
  - SymbolicUtils operand order shifts with unrelated source edits, so the last bit of a
    float result can change between builds. This predates P6.0f and is tracked here.

## D-072 Reproduction 09 pre-registered: the tutorial page is frozen (2026-09-30, P6.1c)

- **What is frozen.** `lib/PottsModels/reproductions/09_cell_sorting.jl` is added to
  `frozen.toml`. Its pre-registered table (spec 09 §9.1) and verdict code can change only
  under a DECISIONS entry. This commit precedes the first FULL run.
- **CI-binding rows (SMOKE+FULL).**
  - V-GG6: the paired 2 SE rule, with the symmetric-J control.
  - V-PRE13(a): mean F_dM(10³) > 0.01.
  - NC1, three clauses: the size-free heterotypic share of cell–cell bonds, mean
    F_dl/(1 − F_dM − F_lM) at 10³ ≥ 0.40; mean F_dM ≥ 0.01; 0 engulfed.
  - The NC1 clause of V-PRE3(a): F_dM(10³) ≥ 0.01.
- **FULL-only rows.** All other §9.1 rows, including V-PRE3(a) itself. **Parked:** V-PRE6,
  V-PRE17, V-OS3 and V-OS4, plus the ⟨n⟩/μ₂ clauses. **Superseded:** V-GG1–5.
- **Rulings.** These are spec-owner rulings, relayed by the models-and-publications session,
  with calibration by the coordinator's agents.
  - **V-PRE3(a)** is FULL-only. The size-free smoke form failed calibration: on seeds
    1001–1020 the 20-seed mean first drops below 0.1 at the 640 save, and 3 of 5 four-seed
    sets fail "by 500".
  - **NC1** became size-free, because the raw F_dl ≥ 0.35 failed one four-seed set in six at
    64 cells. Calibration on seeds 7001–7024: the six four-seed means are 0.442–0.500, and
    the per-seed values are 0.472 ± 0.051.
  - **Aggregate margin** stays at 10 (`graner_glazier_aggregate(n; seed, margin)`). At
    n = 6 the largest difference from a doubled lattice is 1.10 SE. Dispersal runs
    (V-PRE14/15) need a margin of at least 60.
  - **V-PRE16** is checked in `data/graner/generate.jl`, with a 2 % drift rule on annealed
    copies. It is not part of CI.
  - **Time.** Verdicts are taken at the paper's nominal times, with no time tolerance. The
    global scale s ∈ [½, 2] is information only.
- **Review.** Three rounds (two adversarial reviews plus a coordinator check). The spec owner
  ratified the page.

## D-071 Akeeb adhesion check: mid singles `> 0`, not `>= 2` (2026-09-30, coordinator; P6.2c)

- **The failing check.** `lib/PottsModels/test/papers.jl:158` asserted
  `mean(weak singles) > mean(mid singles) >= 2`. Under D-068's μ = 24 default it fails
  every time on seeds 1:4: mid singles are [2, 0, 2, 0], mean 1.0.
  - It fails in 2 of 10 disjoint four-seed groups (seeds 1:40).
  - The old retry seeding fails it at μ = 24 as well (mean 1.5), and at μ = 30 one group
    in ten failed.
  - So the fragility comes from the μ default, not the seeding. The `>= 2` floor sat about
    0.4 SD below the mid mean of about 2.4.
- **Change.** The check becomes `… > mean(mid singles) > 0`. It keeps the paper's
  ordering: strong adhesion gives no single-cell escape (0 on 40 of 40 seeds), mid gives
  some, and weak gives more (weak > mid in 10 of 10 groups).
  - With four seeds, P(all mid zero) ≈ 2e-4 from the ensemble.
- **Frozen file.** Edited under this entry; its `frozen.toml` decision is D-071.

## D-073 `InsertUntil` and `PottsModels.Analysis` (2026-09-30, P6.2a; addendum to D-069)

- **`InsertUntil`** is a host-side layout layer in Potts, exported together with
  `layout_tally`. It is not DSL.
  - A hit needs a live owner that was painted before the layer, with a kind in `into`.
    Cells the layer inserted are never hit again.
  - `N` and `K` are live counts: a hit that takes a cell's last site removes that cell.
  - The stop rule is checked before the first draw and after each hit only. So under
    `misses = :count` it overshoots by trailing misses, as CC3D does.
  - It throws when the allowed sites run out, instead of looping forever.
  - Draws use `StableRNG(seed)`.
  - Pass a `Rational` `fraction` to emulate a script's ratio loop exactly.
- **`PottsModels.Analysis`** is a public submodule under D-051 item 6, not a separate
  package. It holds:
  - the D-069 `find_peaks`, `peak_prominences` and `peak_widths` port, with SciPy's and
    NumPy's BSD notices;
  - `merge_peaks`, `column_tops` and `trapz`;
  - `cell_graph`, built on `CorePotts.contact_graph`;
  - `reachable`, `components` and `centroids`.
- **Exactness.**
  - The distance-filter tie order follows NumPy 1.21 `aquicksort`, including its heapsort
    fallback. NumPy's quicksort is unstable once there are 17 or more elements, and Akeeb
    profiles have 37–47 local maxima.
  - The reviewer found 0 mismatches against the real SciPy 1.7.3 / NumPy 1.23 code already
    cached on the machine (nothing was downloaded): 8000 `find_peaks` cases and 948 argsorts.
  - Widths match non-FMA SciPy builds bit for bit. The arm64 SciPy build fuses one
    multiply-add, so 539 of those 8000 cases differ in the last bit.
  - `trapz` sums sequentially, which is exact for integer profiles.
- **Author data.** On the authors' four stored profiles we reproduce their finger counts
  (12/12/0/0) and areas exactly. Their released data has no lattice snapshots, so the
  cluster metrics cannot be checked against it.

## D-074 `connectivity(k)` matches CC3D: a copy must leave exactly one component (2026-09-30, maintainer)

- **The defect.** `connectivity(k)` accepted 0 components, so a copy could take a cell's
  last pixel or fill an isolated fragment. The API-synthesis review confirmed this with a
  script.
- **The standard.** The authors' CC3D rule rejects any copy whose result is not exactly
  one component (`!= 1`). The shipped Akeeb model therefore allowed copies that CC3D
  forbids.
- **Decision (maintainer, coordinator session, 2026-09-30, "Match CC3D").** The
  constraint rejects any copy after which a constrained cell is not exactly one connected
  component. That includes taking its last pixel, so a connectivity-constrained cell
  cannot die by copies. This is consistent with D-066, where liveness is unchanged: such
  a cell simply cannot lose its last site under this constraint.
- **Frozen tests.** The frozen Akeeb tests in `papers.jl` are revalidated under this entry
  in P6.0m.

## D-075 The target API (api-synthesis round 3) and its breaking batch (2026-09-30, maintainer)

Amended by D-257 (item 7) and D-324: Q5's `All()` coarse-grid clamp default is gone; a coarse mask blends by its masked fraction (Majority between D-257 and D-324).

Amended by D-311: a field with no solver gets the default `ExplicitEuler()`, so "no default solver" no longer holds; a published model's docstring still names its scheme.

- **Source.** `research/api-synthesis.md` at round 3, written by the spec-owner session
  and reviewed adversarially three times by the coordinator's reviewer. Round 3 was
  approved for ratification with no blockers (`/tmp/api-synthesis-review-r3.md`).
  The spec-owner session asked the maintainer "How do you want to ratify the nine §8.1
  answers of the API synthesis?" and relayed the answer verbatim: "Ratify all nine
  (Recommended)". The chosen option was: one decision entry for the whole design and its
  breaking batch, built inside the existing Phase 6 steps, with the reviewer's should-fixes
  as acceptance text.
- **§8.1 answers adopted.**
  - **Q1.** The model's default law and its physics live in `@sweep` (`Metropolis`/`Barker`).
    `MetropolisHastings()` is algorithm-only, as in D-052; `@sweep MetropolisHastings` is an
    error. Precedence is `_law(alg, f)`.
  - **Q2.** Rename `CPMProblem → PottsProblem`. The supertype stays `AbstractSciMLProblem`;
    it is not a DE problem. `SciMLBase.isdiscrete(::AbstractPottsAlgorithm) = true`.
  - **Q3.** No `Wall(kind)`. The frozen frame stays, and the ≈ 4 % null-attempt deviation is
    recorded (01), optionally corrected with `attempts`.
  - **Q4.** Units stay check-only (D-039). A documented `lattice_units` helper goes in
    `reproductions/`.
  - **Q5.** The coarse-grid clamp default is `All()`, with `Any()`/`Majority()` one keyword
    away. P6.11 sweeps it in T10, and it is an author question for Jiang.
  - **Q6.** `components`/`Global()` runs on the checkerboard. A deferred windowed-BFS
    kernel works through a compacted list of local-test failures. Beyond the window it
    rejects conservatively and counts the rejection. A late-state benchmark is the gate.
    `window` is on `components`/`Global()`, not `connectivity(k)` (D-074).
  - **Q7.** The `@on_copy` neighbour-target scatter uses a declared write footprint.
    Sequential lands first; the checkerboard form (4 → 9 colours in 2D) comes second,
    behind the interim D-051 item 5 exception.
  - **Q8.** `a` and `b` are reserved globally; the error suggests `a₀`/`b₀`.
  - **Q9.** One breaking batch with no aliases (D-028 precedent), landed across P6.0m/P6.0m2
    and P6.0c.
- **Amendments** (the §6.1 table is authoritative for the wording):
  - **D-016:** the fingerprint also hashes the solver specification (`field_solver`,
    `ode_solver`, `solvers`, `track`), as a canonical spec string.
  - **D-031 F-1/F-2:** new streams `CorePotts.thinning` and `Potts.init.<var>`. A sub-cycle
    index goes into `draw`'s `local_index` slot and `_color_order!` when `attempts > 1`;
    `attempts == 1` stays bit-identical.
  - **D-032 / AUTHORING §12.2:** `centroid` is allowed in energies once R7 lands.
  - **D-035:** plus one device↔host round trip per declared host pass per firing, each a
    named `@schedule` phase.
  - **D-038:** "the problem's `ode_solver`" (default `ExplicitEuler()`).
  - **D-051 item 5:** time-boxed exceptions (superseded by D-332: no sequential-only forms). `@on_copy` neighbour-target writes and
    `interfaces(k,k)` energies are sequential-only until P6.12/P6.7; `CheckerboardCPM`
    rejects such a model by name. Q6's per-model sequential fallback is covered here too.
  - **D-057:** `paint!(op::LayoutState, l, lat)`; every layer is rewritten in the same
    change.
  - **D-068/D-071:** Akeeb `clock`/`cue` become `at_init` expression defaults at P6.4a,
    with their own `papers.jl` re-baseline (separate from P6.2a2's StableRNG one).
  - **R4:** `components` is also a cell-scope built-in with an exact after-value.
  - **AUTHORING §6 / P6.0c:** `field_solver` (required when a field exists), `ode_solver`
    and a symbolic-keyed `solvers` map become `PottsProblem` construction keywords.
    They are compiled at the existing codegen point, removed from `@sweep`, and are not
    algorithm fields. `remake` is the override. `Adaptive(alg; abstol, reltol)` stays as
    the bundle; `ExplicitEuler(; substeps, lower)`.
  - **Clarify only:** D-052 (law versus correction), D-049 F-1 (proposal in
    `@relations`), D-051 item 2 (Bernoulli thinning on the checkerboard), and P6.5b
    (ownership hooks apply `clear_on_ownership_change` only; `@on_copy` never fires from
    the lifecycle).
  - **Unchanged, applied:** D-029, D-031 F-13 (`PottsStats` names stay), D-046 (`track`
    and `solvers` resolve in Potts; algorithms carry only run-time values), D-058 item 4,
    D-053 item 9 / D-065 Q9, D-066 item 5, D-074.
- **The breaking batch (Q9).**
  - `CPMProblem → PottsProblem`.
  - `field_solver`/`ode_solver` leave `@sweep` and become `PottsProblem` keywords, with
    the `solvers` map. Every Merks call passes `ExplicitEuler(substeps = 2, lower = 0.0)`
    explicitly, and a bare call is a construction error.
  - `track` becomes a construction keyword.
  - The D-016 fingerprint extension; checkpoints taken before it fail by design.
  - `Adaptive` kept as the bundle; `ExplicitEuler(; substeps, lower)`.
  - `a`/`b` reserved; the `Chemotaxis` `when` default; `connectivity` per D-074; the P6.0c
    and P6.5b rewordings.
  - Not in the batch: the `PottsStats` names.
- **New R-items:** R0b, R17 (initialization as the `at_init` host phase, first consumer
  P6.4a) and R18 (named terms). The widened or decided R-items are as in §6.2.
- **Build.** No new step order. §6.4 maps each primitive onto the ROADMAP row that first
  consumes it. The round-3 reviewer's should-fixes are acceptance text on those rows
  (P6.0c, P6.3a, P6.9 and P6.4b in ROADMAP).
- **Coordinator scheduling note.** §6.4 places the rename and `isdiscrete` in P6.0m.
  P6.0m's frozen test and implementation were already in flight, so they land as
  **P6.0m2**, immediately after P6.0m and before P6.0c.

## D-077 MTK discrete-time components (2026-09-30, P6.0k; extends D-038 and D-065 Q9)

Amended by D-256: G1 no longer applies; full ModelingToolkit left the dependencies, and discrete components compile through ModelingToolkitBase's `mtkcompile` only.

- **What.** Boolean and discrete networks are plain MTK clocked Systems (`Shift`) in
  `@components`. There is no Potts helper (D-065 Q9).
  - Each node is a cell or model variable `name₊x`. A Bool node is stored as exact 0/1.
  - One fused phase runs per (scope, clock), after the ODEs and before links and the
    lifecycle. It runs only for live cells of the component's kinds.
- **Semantics: Jacobi.** Every component that ticks at an MCS reads every other
  component's, clock's, scope's and cell's pre-tick values.
  - Scratch slots `x__tick` are published after all ticks when there are several tick
    phases, or when a cell-scope rule reads another cell's slot (`at`/`gather`/`population`
    over a discrete slot). Otherwise slots are written directly.
  - Scratch costs about 45 ns per MCS on the fixture network, within noise on a whole MCS,
    with zero warm allocations.
  - Models without discrete components generate the same code as before (canonicalised).
- **MTK gaps and workarounds** (register: `research/mtk-discrete-components.md` §4):
  - **G1.** Full ModelingToolkit rejects clocked systems and replaces MTKBase's compiler.
    The weak extension `PottsModelingToolkitExt` compiles through MTK's
    `discrete_compile_pass` hook (`PottsDiscretePass(sys)`, re-entering MTKBase's
    `__mtkcompile`), with compat MTK 11.45 and MTKBase 1.77. `check_compatible()` checks
    the hook once per session. Slots are sorted by name, so generated code is identical
    with or without full MTK (pinned by `test/mtk_extension.jl`).
  - **G2.** No `ShiftIndex()`. Use `ShiftIndex(t, 0)` or `ShiftIndex(Clock(n·mcs_duration))`.
  - **G3.** MTKBase compiles `Sample`/`Hold` silently wrong, and hybrid systems are
    unsupported. `D`/`Sample`/`Hold` are rejected in a discrete component. Write two
    components coupled by `@equations`.
  - **G4.** No clock partitioning: one clock per component.
  - **G5.** `DiscreteProblem` throws for Bool unknowns or parameters. This is not on
    Potts' path; tests use hand-written tables.
  - **G6.** `DiscreteProblem` ignores the period. Potts reads `VariableTimeDomain`; the
    period and phase must be whole MCS, with 0 ≤ phase < period.
  - **G7.** Bool symtypes are not enforced by MTKBase. Bool leaves use `_nonzero`
    stand-ins, and a non-Bool rule for a Bool node is rejected.
  - **G8.** MTK initialisation is not run (it is ill-posed for Boolean maps). Nodes and
    lags need defaults or operating-point values.
  - **G9.** Asynchronous updating has no MTK form. Use a per-cell `rand()` coupling with
    `ifelse` rules.
  - **G10.** `x(k+1) ~ f(x(k))` is rejected. Write `x(k) ~ f(x(k-1))`.
  - **G11.** Array variables become one scalar slot per element (`name₊z_i`,
    `name₊z_i_j`), and duplicate slot names are an `ArgumentError`. Element lag slots have
    no default (as G8), and the operating point takes elements, not the array.
  - **G12.** Use `Clock(dt; phase)`; there is no positional phase.
  - **G13.** An indexed node read was Real-typed. A Bool node read at an index is now
    Bool-typed (`_nonzero(at(x, j))`).
  - **G14.** `Clock(n)` ticks one MCS later than `Every(n)`, because MTK clock time has
    t = 0 as the initial state. `Clock(n; phase = 1)` aligns them.
  - **G15.** An under-determined node surfaces MTK's `ExtraVariablesSystemException`. It is
    wrapped as "every discrete variable needs an update `x(k) ~ …`".
- **Review.** Three adversarial rounds; round 3 approved.
- **Follow-ups (P6.0k2):**
  - F1: `Pre` of a discrete node is rejected with a confusing message.
  - F4: the narrowed catch still relabels internal Potts `MethodError`/`BoundsError`.
  - F6: cosmetic double `_nonzero`.
  - Cell ODEs reading other cells' ODE state are Gauss–Seidel and race on the GPU (N3),
    as its own item.

## D-076 P6.0m semantics and the `a`/`b` re-freezes (2026-09-30, coordinator; implements D-074 and D-075 Q8)

- **Chemotaxis `when` (D-075).** `Chemotaxis(c; strength, response, kinds, when)` defaults
  to `when = (new != 0)`, so a retraction (where the medium gains) gets 0.
  - `when = true` means every copy, retractions included. Any other condition selects
    exactly its copies; for example, `old == 0` selects extensions only.
  - The gate is `isempty(kinds) ? when : (kind[new] ∈ kinds) & when`, so with `kinds`
    given, retractions stay 0 whatever `when` says.
  - The frozen `p6_0m_defects.jl` has a header comment that says "default `when = true`".
    This entry supersedes that comment. Its assertions already match D-075, so it is not
    re-frozen.
- **Connectivity (D-074).**
  - `connectivity(k)` (`rule = :local`) is `local_components == 1`, and CorePotts
    `locally_connected` is `old == 0 || local_components == 1`. Zero pieces (the last
    site, an isolated fragment) are rejected like two.
  - `rule = :arc_or_pair` keeps TST's `ConnectivityPreservedP` semantics
    (`ring_arcs <= 1 || ring_cells == 2`; zero arcs pass). D-074 covers the local rule
    only; changing Merks' ring rule is the maintainer's call.
- **`a`/`b` reserved globally (D-075 Q8, coordinator's reading of "globally").** No kind,
  parameter (vector and kind parameters included), structural parameter, variable,
  observed quantity, relation, relationship or component may be named `a` or `b`.
  - It is enforced in `@potts_model` (`_declare!`) and in the programmatic `PottsSystem`
    (inner constructor `_check_reserved_names`), which also covers `extend`, `_replace`
    and component flattening.
  - The error suggests `a₀`/`b₀`.
  - Component-internal names (`comp₊a`) and local bindings inside expressions are
    unaffected.
  - `src/precompile.jl` renames its site variable to `mark`.
  - Open nit: `@extend a = Base()` still binds a local `a`; it is harmless, because
    `_edge_scope` rebinds it.
- **Fresh integrals (D-042).** When an update block writes a variable of `x` bare, a read of
  `integral(x)` in that block sees the new values.
  - The integral is recomputed after the writing stage and before the next reader. A
    gated reader gets a gated refresh.
  - There is an end-of-block refresh when equations, the lifecycle, link rules, discrete
    ticks (D-077) or the temperature read it.
  - Integrals whose operands no update writes cost no extra pass.
- **Re-freezes.** Two frozen acceptance files declared kinds named `a`/`b`, which D-075 Q8
  now rejects. Both are re-frozen under this entry as pure kind renames: no count,
  tolerance, seed, run length or assertion changed. The review verified both.
  - `acceptance/p6_0f_rule_cadence.jl` (was D-053): kinds `a, b` → `ka, kb`. The new
    sha256 is `9bf38772…0821`.
  - `acceptance/p6_0a_division_kinds.jl` (was D-054): `:a` → `:ka` at line 72. Without
    this rename, the `@test_throws ArgumentError` would pass on the reserved-name error
    instead of on the division conflict it tests. The new sha256 is `438fff83…5544`.
  - The re-freeze commits follow the first fix commit, 9ddb3b3, rather than preceding it.
    9ddb3b3 does not yet reserve kind names, so each commit is green.
- **Akeeb.** The frozen `papers.jl` band was revalidated under D-074, and all checks
  passed:
  - band: 40/40 seeds, mean divisions 583.6 against 585.0 on base;
  - singles: 40/40;
  - motility: 12/12;
  - adhesion regimes: identical to base.

## D-078 P6.0c solver placement: the semantics settled in review (2026-10-01, P6.0c; implements D-075 AUTHORING §6, amends D-016 and D-038)

- **Placement.** `field_solver`, `ode_solver` and `solvers` are `PottsProblem` construction
  keywords. They are resolved in Potts (`_resolve_solvers` → `SolverSpec`, one solver per
  integrated variable, by name) and compiled at the one codegen point (`_problem_function`).
  - `@sweep` rejects them, and any unknown keyword. CorePotts algorithm types carry none
    (D-046).
  - `field_solver` is required when the model has an integrated field, even if `solvers`
    covers every field, and is an `ArgumentError` otherwise.
  - `ode_solver` defaults to `ExplicitEuler()`; `substeps = nothing` means 1 for ODEs. It
    is accepted, with no effect, on a model without ODEs.
  - A `solvers` key is a variable, a name, an MTK component variable (`comp.x` /
    `Symbol("comp₊x")`) or a component (all its integrated unknowns). A field key takes
    only `ExplicitEuler`.
  - Duplicate keys (including one given through a component), parameters and
    non-integrated variables are `ArgumentError`s.
  - `track` moves to P6.3a.
- **Several solvers stay Jacobi** (D-038, D-077). A scope's ODE unknowns are grouped by the
  solver's canonical string, one phase per group, in order of first appearance.
  - With one group, the phase writes directly and the generated code is unchanged.
  - With several, each phase writes scratch `x__ode`, and one `CopyPhase` per unknown
    publishes after the scope's last group. Every rate then reads the start-of-step value
    of its own cell's (or the model's) unknowns.
  - Cell groups publish before model groups run, and cross-cell reads within a group stay
    Gauss–Seidel (D-077 N3, P6.0n).
  - After-MCS order is unchanged: updates, then field steps, then cell ODEs, then model
    ODEs, then discrete ticks, then links.
  - `_ode_layout` adds or removes exactly the scratch slots. It is applied at
    construction, at a solver `remake`, and to every `u0` through `remake_state` (symbolic
    maps and `CPMState`s, in `remake` and `reinit!`).
  - Declared names ending in `__ode`, `__tick` or `__next` are rejected.
- **`remake`.** `remake(prob; field_solver | ode_solver | solvers)` goes through CorePotts
  `remake_function(f.sys, prob; kw...)`. The default is an ArgumentError naming the
  keywords.
  - Potts rebuilds `f` and re-lays out `u0`, keeping p, seed/replica/repeat (the RNG key)
    and the frozen mask.
  - `remake(prob; p | u0 | seed)` never regenerates code.
  - Cost on Merks 100²: about 0.3 s codegen plus 0.4 s JIT for a new spec, a few ms for a
    spec already compiled.
- **D-016, amended.** The fingerprint is `_code_hash` of every generated function, seeded
  by two strings:
  - a canonical structural string (lattice dims, boundaries, domain, geometry, spacing,
    neighbourhood and `T`, by content), never by `hash` of package structs, which falls
    back to `objectid`;
  - when anything is integrated, the canonical solver string: fully qualified types,
    primitives and ranges by `repr`, closures by their captures, sorted dicts, sets and
    kwargs. It depends on solver package versions.

  `_code_hash` strips all line numbers, including those inside macro calls. It reads
  `+`/`*` calls flattened across same-operator nesting, with operands in printed order:
  Symbolics' term order and grouping depend on the build and change rounding only.

  So the same source at another path or build fingerprints alike. The coordinator verified
  this at merge against a `git archive` copy, for 7 problems including Merks. Checkpoints
  from before P6.0c fail by design (D-075 Q9).
- **Adaptive.** The integrator's `p` is set before `reinit!`. Before, its initial-dt guess
  evaluated the previous cell's tuple on the CPU, and a stale host snapshot on a device.
  This changes CPU `Adaptive` trajectories within solver tolerance; Metal now matches the
  CPU exactly. Fixed-step results are unchanged.
- **Ensembles.** `solve(ens, ::CPMAlgorithm)` with no ensemble algorithm runs
  `EnsembleThreads` on the CPU and `EnsembleSerial` otherwise, forwarding `backend`. It is
  not piracy and adds no ambiguities.
- **Merks.** It needs `field_solver = ExplicitEuler(substeps = 2, lower = 0.0)`. Its results
  are bitwise unchanged: the five digests recorded on 1092ada match.
- **Review.** Three adversarial rounds.
  - Round 1 blocker: split solver groups were Gauss–Seidel.
  - Rounds 2–3 blocker: build-dependent fingerprints. The last residual, nested `+`
    grouping, was fixed by the coordinator with the round-3 reviewer's verified patch.
  - Follow-ups are in P6.0c2.

## D-079 P6.0l: links to a copy-killed partner (2026-10-01, P6.0l; implements D-066 item 5)

- **The skip.**
  - `link_delta` loads the partner's volume once. It skips the partner when the volume is 0, and otherwise computes the centroid from that same load (`_centroid`), so a race can never divide 0 by 0.
  - `total_energy` sums an edge only when both ends have volume > 0.
- **Boundary (c).** Each `@link`/`@unlink` host phase first drops every link of a volume-0 cell, before any condition is evaluated or any link created.
- **Boundary (a) is met by slot reuse.** The lifecycle plan clears the link rows of every daughter slot before any sweep, so a stale link never reaches a new occupant. Otherwise, links of a copy-killed cell persist, and are skipped, until a (c) boundary or reuse. The store is a fixed `maxdeg × capacity` matrix, so this does not grow it.
- **Checkerboard.**
  - Generated models claim link partners (`link_claims`), so there is no race.
  - A hand-written model without `link_claims` may read a racing partner's moments one colour stale, but never 0/0.
- **Open: D-066 item 4** (P6.0r).
  - Cell and cluster terms of `total_energy` still sum over every slot.
  - The killing copy's ΔH differs from the H difference by exactly item 4's edge credit (reviewer probe: 4.56 and 146.55, error ≤ 3e-14). Copies after the death match exactly.
  - The self-check helpers do not credit it yet.
- **Unchanged code.** The generated code of the six published models is unchanged once operand order is canonicalised (D-070).
- **ROADMAP correction.** Before this fix the solve ended with `Failure` (`STATUS_NONFINITE`) within about one MCS of the death, rather than freezing silently as the ROADMAP row said.

## D-080 P6.0m3: `integral(Pre(x))` (2026-10-01, P6.0m3; refines D-042, D-076)

- **In an update block,** `integral(Pre(x))` is the fold of x's block-start values over σ as the block sees it (post-sweep in `@after_mcs`). It is its own cell slot, refreshed once at the start of the after-MCS phases; in `@before_mcs` the MCS-boundary refresh serves it.
- It creates no `x__pre` snapshot and no dependency on x's writer. `_to_snapshots` never rewrites inside integrals.
- An integral reading block-written variables both through `Pre` and bare is an `ArgumentError`, because no single refresh point gives both.
- **Outside update blocks** (equations, division conditions and rules, link rules, discrete ticks, temperature, `@observed`, `sol[…]`), `integral(Pre(x))` is an `ArgumentError`. Before P6.0m3 it read the block-start fold through the shared slot in equations and the lifecycle, but the post fold in observed queries, while a bare `Pre(x)` there is the stored value. Rejecting it is safer than either meaning; keep the fold in a cell variable (`s ~ integral(Pre(x))` in the block).
- `Pre(x, k)` inside integrals is unaffected.
- Generated code is unchanged for models without `integral(Pre(…))`: 75 of 81 fingerprints identical; the 6 that changed all use `integral(Pre)`.
- Review: approved in round 1; the coordinator corrected the AUTHORING wording and the mixed-integral hint. Follow-ups: P6.0t (refresh waste), P6.0u (temperature location nit).

## D-081 P6.0d: the frozen-kind mask follows lifecycle events (2026-10-01, P6.0d; coordinator)

- **Where.** The mobility mask is refreshed by CorePotts' integrator after `run_lifecycle!` on every MCS that had lifecycle events (transitions, divisions, removals), through the existing `remake_frozen(f.sys, prob, state)` hook. Not in Potts' generated lifecycle: CorePotts' own `Lifecycle(trigger; kind)` transitions must be covered, and P6.4c's `@transition` then inherits the fix.
- **Cost.** Nothing on quiet MCS (`run_lifecycle!` already returns early); one O(sites) pass on MCS with events, which already synchronise with the host (D-035).
- **Count.** The number of mobile sites may change, so it can no longer be a constant of the integrator context; `reinit!` accepts a state whose frozen-site count differs.
- **Callbacks.** A `DiscreteCallback` that writes `kind` directly is not tracked; it must call the public refresh (or `reinit!`). Not pinned by the frozen test.
- **Acceptance** (frozen `p6_0d_frozen_kind_mask.jl`): a cell that becomes frozen by a transition never moves again; a released cell moves; the negative control (a transition to an unfrozen kind) keeps moving. Sequential and Checkerboard. The fixture installs a CorePotts `Lifecycle` with `remake(prob; f = g)` because Potts has no symbolic transition before P6.4c.
- **Round 2–3 and merge** (from the reviews; supersedes the Cost and Callbacks bullets above where they differ).
  - **Hooks.** `frozen_kinds(sys)` (a tuple of Int32 kinds: the standard rule — a site is frozen when its owner's kind is listed or it lies outside the domain) implies `frozen_varies(sys)`. The default `remake_frozen` applies the standard rule, so `remake`, `init` and checkpoint resume see the state's own mask; `PottsProblem` builds the mask when `frozen` is omitted and rejects a different `frozen` when frozen kinds are named. A custom `remake_frozen` must also define `frozen_varies(sys) = true`; `init` warns once when it does not. Potts defines only `frozen_kinds`.
  - **Device cost.** Models whose mask cannot vary (no `[frozen]` kind: every published and gate model, domain-only and user static masks) never refresh. Otherwise each event MCS runs one device kernel; its two counts travel in entries 2–3 of the lifecycle's `count` and are read only with the next lifecycle read-back (12 B instead of 4 B on that one MCS; D-089 moves them off the read-back entirely). `stats.attempts` for the MCS that ran with the old count is corrected exactly; `solve!`, `checkpoint` and any direct `refresh_frozen!`, `set_state!` on `kind`, `u_modified!` or `reinit!` flush pending counts. On a device no mobile-site list exists (`MaskMobility(frozen, nothing)`; the count lives on the host).
  - **API.** `refresh_frozen!`, `frozen_sites(prob, u)` (MakiePotts frames use it per saved state) and `u_modified!` (re-exported from SciMLBase) are exported; `frozen_varies`/`frozen_kinds` are public hooks. `PottsStats.refreshes` is new, so checkpoints from before this item do not load. A lattice that becomes fully frozen mid-run makes 0 attempts per MCS.
  - **Review.** Three implementer rounds; the coordinator applied the final read-back fix (ee2331b: 4 B with its sync unless counts are pending). Fingerprints of every published model unchanged; CPU warm timings within noise.

## D-082 P6.2a2: `akeeb_state` on `InsertUntil` and StableRNG (2026-10-01, P6.2a2; amends D-068, D-075)

- **Construction.** `akeeb_state` is `layout(akeeb_layout(...))`: an internal follower-slab layer (`_AkeebSlab`, using the D-057 `paint!` API, because `Tiling` cannot express the clipped right column with x-fastest ids) overlaid with `InsertUntil(:leader; into = [:follower], fraction = 1//4, misses = :count | :retry, region = (2:X, 2:slab−1))`, plus clocks from `StableRNG(seed + 1)` with the old recipe. `akeeb_layout` is exported and validates the lattice (width, rank, height above the slab).
- **Counted inventory.** `only(last(layout_tally(akeeb_layout(...), lattice)))`.
- **Split warning.** The overlay's split-cell warning is expected for the published slab; `akeeb_state` silences it with `Logging.with_logger(NullLogger())`, which would also hide any other log raised inside that `layout` call (none today; errors still throw).
- **Same law as before.** MersenneTwister → StableRNG leaves the 99×60 division onset unchanged (120 seeds each): first division at MCS 184.0 ± 20.4 vs 186.1 ± 20.3; no division by MCS 200 in 28/120 seeds for both; 48.8 vs 49.4 divisions by MCS 300. The smoke tests move from 200 to 300 MCS, removing a latent flake of about 23 % per seed.
- **Published ensemble.** Under StableRNG 589.7 ± 14.7 divisions (seeds 1:40, range 557–616), inside the frozen band [535.8, 634.2]; seed 1 gives 595 divisions and 196 singles.
- **Gate.** `akeeb_99x60` warm cost unchanged in-process (ratio ≤ 1.006); no re-baseline.
- **Known limitation.** StableRNG streams for seeds `s` and `s + 1` differ by a draw-wise constant shift. No coupling was measurable here (3000 seeds), but sub-stream seeds should come from a stable mixer, not `seed + k`: P6.0w.

## D-083 P6.0r: a killing copy's ΔH drops the dying cell's links (2026-10-01, P6.0r; maintainer; amends D-066 item 4)

- **Maintainer decision** (2026-10-01, asked by the coordinator): "Yes, ΔH = H change (Recommended)".
- **ΔH.** For a copy that kills its old owner `o` (o's last site), `link_delta` evaluates o's edges at the pre-copy state only and removes them: the edge term goes from E(before) to 0. So for every copy

      ΔE(copy) == H(after) − H(before) + E_cell(o, empty state)
                  [+ E_cluster(cluster[o], empty state), if that cluster has no alive member left]

  with no edge credit. In linked models with E_cell(empty) = 0 (e.g. `λ·volume²`), ΔH equals the H difference exactly. The cell and cluster credits stay as in D-066: ΔH pays the full cell-term change to the empty state.
- **Dynamics.** A linked cell under spring tension can now be copied away (its springs vanish with it). No published model uses links, so no published result changes.
- **`total_energy`** sums cell terms over alive cells and cluster terms over roots with an alive member (one marking pass, not O(n²)); free slots contribute nothing.
- **Self-check helpers** (`lib/PottsModels/test/runtests.jl`, `test/symbolic.jl`, `test/audit.jl`) add the cell and cluster credits for killing copies and no edge credit.
- **Cost.** One volume load of `o` (shared with `centroid_shift`) and one branch per link of `o`; a killing copy evaluates fewer terms than before.
- **Acceptance:** frozen `p6_0r_killing_copy_energy.jl` (brute force over every copy of a linked state; Sequential and Checkerboard trajectories through a killing copy; dead cells and clusters leave H; a stretched one-site cell is killed in a run on CPU and Metal; negative controls).

- **Fingerprints** (merge, from the review). `total_energy`'s generated code is part of the D-016 hash, so every published model's fingerprint changes with this item; checkpoints taken before it fail to load, by design. The ΔH change itself lives in `CorePotts.link_delta`, which is not hashed: a linked model's fingerprint is unchanged although its dynamics changed. No stored checkpoints exist.
- **Review.** Approved in round 1. `link_delta` cost in-process, base vs HEAD (64 cells × 4 bonds, 72²): sequential 59.38 vs 59.43 ns/site, checkerboard 61.00 vs 61.36, zero warm allocations. Killing copies brute-forced on hex Hex(2) periodic (surface, `major_length`, links), 3D Moore(1) and dead-root clusters: worst gap ≤ 2.4e-12. The coordinator added a free-slot `total_energy` test and fixed a docstring and a test comment (b3c9559).

## D-084 P6.0k2: `@components` rejections and fixes (2026-10-01, P6.0k2; amends D-077)

- **F7, rejected component features.** Before compiling, a component System with MTK `initialization_eqs`, `discrete_events`, `continuous_events`, `jumps` or `brownians` is an `ArgumentError` naming the component, the field and a workaround (`brownians` was added at merge from the review: they were silently dropped, giving deterministic trajectories). After compiling, a binding whose left side is, or whose right side reads, a coupled parameter is an `ArgumentError`. `guesses` stay ignored (Potts runs no MTK initialisation; documented). Other bindings were already rejected elsewhere; their messages not naming the component, and MTK `tstops`/`assertions` being ignored, are P6.0u.
- **F1.** `Pre(name)` of a component variable is substituted whole; for a discrete slot `Pre(x)` is the slot itself (`lower` already lowers `Pre(x)` to `x`, D-077 Jacobi), so `Pre(grn.x)[j]` and `Pre(grn.x[j])` compile and match the plain reads.
- **F6.** `lower` collapses `_nonzero(at(_nonzero(v), j))` (also under `Pre`); the inner value is always a Bool.
- **F4.** Only MTK's compile call is wrapped (`_mtk_compile_call`). An error whose innermost frame outside Base and the stdlib is Potts' `src/` or `ext/` propagates unchanged; others are relabelled "ModelingToolkit cannot compile" with the G15 hint. This is "who raised it", not "whose bug it is": a Potts misuse that MTK rejects is still relabelled. Julia 1.12 records stdlib frames under the build machine's path; the check matches `share/julia/stdlib/` (fixed at merge from the review).
- **Code.** Fingerprints of every published model and the P6.0k fixtures are byte-identical. Build time for component models +1–3 % (noise level); published models have no components.
- **Observation.** The `Clock(2)` and `ShiftIndex` fixtures fingerprint the same: P6.0p.

## D-085 P6.0v: GPU host-transfer counters and audit (2026-10-01, P6.0v; user request)

- **User (2026-10-01):** every synchronise, host↔device copy or host-side work during a Metal MCS must be either unavoidable or removed. P6.0v is the audit and the instrumentation; P6.0v1–v3 remove what the audit finds (ROADMAP).
- **Counters.** `PottsStats` gains `syncs` (explicit `KernelAbstractions.synchronize`), `transfers` (host↔device copies; one contiguous array = 1, and each array leaf of an `Adapt.adapt(Array, …)` snapshot = 1) and `transfer_bytes` (`sizeof` of the device array copied). They are summed by `merge` and restored with checkpoints. Every such call in the step path goes through one helper that counts. Device→device copies and device `fill!` are not counted; on the CPU backend nothing is counted.
- **Scope.** `step!` and the paths it reaches (lifecycle, `HostPhase`, `_AdaptiveODE`, refresh), plus saves and `integ.u` (counted; tests assert lower bounds only for those).
- **Frozen acceptance** (`p6_0v_transfer_counters.jl`): exact long-term targets only. CPU counters are 0 on every gate model. On Metal, a quiet MCS costs 0/0/0 B on Graner–Glazier, Wortel Act and Merks, and exactly 1 sync / 1 transfer / 4 B (the D-035 event-count readback) on OpenVT, Akeeb and a division fixture. Event and `HostPhase` MCS: invariants only (≥ 1, non-decreasing), because P6.0v1/v2 change them. Exact current-path counts live in an ordinary, non-frozen regression test that later rows update.
- **Audit document** `docs/design/research/gpu-host-transfer-audit.md`: every call site with when it fires, how much it moves, whether it is necessary, and its device-side replacement; codegen quality on Metal; the quiet-MCS baseline per gate model.
- **Review and merge.** Two review rounds plus a polish commit. A QA guard fails on any raw `synchronize`/`Array(`/`copyto!`/`unsafe_copyto!`/`Vector(`/`convert(Array` outside the counting helpers, against a `file => count` allowlist with reasons. On Metal, a test-only counter on `Metal.wait_cmdbuf!` checks that GPU waits = `syncs + 2·transfers` on quiet and event MCS of every gate model; Merks (6 implicit waits per MCS from Metal.jl's device→device `copyto!`) is `@test_broken` until P6.0v3, and a Metal.jl version other than 1.10.0 fails loudly. Partial read-backs count `n·sizeof(T)` bytes, so a quiet lifecycle MCS stays 1 / 1 / 4 B. **Implicit waits** (device→device `copyto!`, `UInt8` `fill!`, pointer conversions) are syncs under the user's standard and go to P6.0v3 (rule P6.0v8). D-089 later sets the quiet-MCS target to 0 / 0 / 0 (P6.0v1).

## D-086 P6.0n: cell ODEs are Jacobi across cells (2026-10-01, P6.0n; amends D-078, D-077 N3)

- **Supersedes** D-078's "cross-cell reads within a group stay Gauss–Seidel (P6.0n)".
- **Which reads.** A cell ODE rate may read other cells' ODE unknowns: an indexed read `y[j]` (including inside a gather), or a population fold left in the kernel because it reads `time`.
- **Start-of-step state.** Every such read sees the state at the start of the MCS's ODE step, held over all stages and substeps, under both algorithms, on the GPU, for every solver (adaptive included) and whatever the cell labels.
- **Scratch trigger.** `_ode_reads_other_cells` flags an `at`/`at2` whose indexed variable is a cell-ODE unknown (except a literal `x[id]`), a gather through the `at` nodes in its body, and an unhoisted `population` whose body reads one. When it fires, the cell scope writes scratch `x__ode` even with one solver group. Without such reads and with one group, code and fingerprint are unchanged.
- **Own reads.** Only bare `x` and a literal `x[id]` outside folds read the cell's advancing stage value. Index expressions also see the stepped locals (`w[f(y)]`). Every other indexed or fold read sees the held start-of-step value, including one that lands on the current cell (`y[max(id, 1)]`, a gather's `y[owner[n]]` with `owner[n] == id`, the own term of a fold left in the kernel).
- **Unchanged.** Model ODEs still see the cells' new values (D-077 N3). Hoisted folds are computed once before the cell ODEs.
- **Review.** Two rounds; round 1 found that index expressions had silently switched from the stage value to the held value (fixed). Fingerprints of every published model and of the cell-ODE fixtures without cross-cell reads unchanged; Metal device code of the frozen fixtures unchanged between rounds. Follow-up: P6.0x (gather allocation in cell-ODE rates, pre-existing).

## D-087 Initial-state follow-ups approved (2026-10-01; user; amends D-075 §3.3)

- **User decision** (2026-10-01), on the coordinator's two recommendations from `research/initial-state-review.md`: "i like both recs".
- **Also relayed verbatim by the peer session** (spec owner) from the user's answers: (1) "Approve (Recommended)" for the `merks_state` port (delete the hand loop; Merks uses `Scattered` with StableRNG and gets the P6.1a7 mask speed-up; gates are statistical, re-run, not bit-matched); (2) "Replace, with doc recipes (Recommended)" for `BrickWall`/`Plane`/`Spheres` (removed as named layers; the docs show each as a short recipe).
- **`merks_state` → `Scattered`** at P6.3d: `Scattered(282, (7,7); region, kinds = [:endothelial], seed, gap = 1)` replaces the hand-written loop. Same algorithm (draw-for-draw identical under a shared StableRNG); the stream moves from MersenneTwister to StableRNG, so each seed gives a different layout with the same law. The gate's Merks case changes its initial state: re-check the gate (no re-baseline unless it fails, D-048) and re-pick test seeds where needed.
- **General layers replace named ones** (amends D-075 §3.3): `BrickWall` becomes `Tiling(size; stagger, widths, partial = :wrap)` at P6.4d (confirm 04's layout reproduces exactly); `Plane`/`Spheres` become `Fill(region)` and `Objects(Sphere(…), points)` at P6.5c. No named aliases: the docs show each as a short recipe (e.g. a staggered `Tiling` for a brick wall).

## D-088 P6.0e2: primes of non-site quantities are Potts errors (2026-10-01, P6.0e2; amends D-061)

- `x′` is bound only for a site/field variable `x`. Reading `x′` where `x` is any other declared or `@extend`-inherited quantity (cell or model variable, parameter, kind, observed quantity, relation or edge variable) is an `ArgumentError` naming `x′` and saying "primes exist only for site/field variables"; cell variables get the hint `x[owner′]`.
- **Where.** The generated constructor runs its section code under `try`/`catch` and translates an `UndefVarError` for a name ending in `′` (`Potts._prime_error`, with a name ⇒ description table built at expansion, and the `@extend` bases). Local names `x′` (`let`, generators, closures, keyword names) are never affected; other errors and ordinary typos are rethrown unchanged; the happy path pays nothing. Round 1's static scan of the sections was dropped because it rejected such locals.
- **Declarations.** Every `PottsSystem` construction (macro, `extend`, components, programmatic) runs `_check_primed_names`: a declared `x′` beside a site/field `x` is rejected. Lone primed declarations stay legal (coordinator scope).
- **Residual.** An untranslated `x′` error from a hand-written (non-`@potts_model`) `@extend` base is labelled with the outer model's description: P6.0u.
- **Code.** Fingerprints of every published model unchanged; constructor time within noise.

## D-089 No synchronize on a quiet MCS: lifecycle planned on the device (2026-10-01; user; amends D-035, D-085)

- **User decision** (2026-10-01), asked by the coordinator after the P6.0v audit: "Remove it, device-side (Recommended)".
- **Rule.** On a GPU backend, lifecycle events are planned and applied on the device every lifecycle MCS, with no host decision and no read-back of the event count. Events keep their exact MCS (no backend difference). A quiet MCS of every model costs 0 syncs / 0 transfers / 0 B. D-035's "one 4-byte readback per checked MCS" is withdrawn for GPU backends; the CPU path is unchanged.
- **Consequences.**
  - P6.0v1 builds the device planner (daughter-id allocation, rule-carrying events, cluster handling, link updates and tracker updates on the device) and drops the trigger read-back.
  - Frozen target (b) of `p6_0v_transfer_counters.jl` (1 / 1 / 4 B per quiet lifecycle MCS) changes to 0 / 0 / 0 B: P6.0v1 re-freezes that file under this decision (D-060 style; only (b)'s numbers change).
  - P6.0d's deferred mask counts (D-081) must move off the read-back too: they stay on the device until a host read that already happens (save, `solve!` end, `checkpoint`), and `stats.attempts` on a device is exact only there.
  - The lifecycle statistics (`stats.lifecycle`) are read at those same points.


## D-090 P6.0s + P6.0v7: a fair machine lock; Metal timings to GPU completion (2026-10-01; coordinator, from the P6.0v audit)

- **Fair lock (P6.0s).** `tools/exclusive.sh` becomes a FIFO ticket queue: waiters are served in arrival order, so a waiter queued before an A/B runs before the A/B's second round (holding one lock for all A/B rounds cannot satisfy this: a waiter would wait for the whole A/B). All lock and queue state lives under paths starting with `/tmp/potts-exclusive`. Mutual exclusion, exit-status pass-through and the stale rule (a dead holder's state older than 3 h no longer blocks; live holders and waiters refresh their tickets) are kept.
- **Metal timings (P6.0v7).** Whenever a gate or `ab_one` measurement runs on a device backend, the timed expression is `step!` followed by `KernelAbstractions.synchronize(backend)`. Before this, Graner–Glazier and Wortel Metal numbers measured host enqueue only (gate 15 vs 86–140 ns/site with synchronize for GG; 46–60 vs 150–210 for Wortel), so earlier Metal A/B verdicts on those two models said nothing about GPU cost. CPU rows are unchanged. The Metal rows of `benchmark/baseline.toml` are re-measured once, under one lock.
- **Frozen acceptance** `benchmark/test/p6_0s_v7_tooling.jl` (listed in PottsModels' frozen.toml by relative path): ticket fairness against a sandboxed `ab.jl`, mutual exclusion, exit status, stale rule; a mock-device synchronize check for `gate.jl`'s `measure`; a structural check on `ab_one`; and a Metal part comparing GG 72 timings with `step!` + `synchronize`.
- **Review and merge.** Two review rounds. Round 1 found waiter starvation by dead tickets and stray queue entries; round 2 (approved) makes a ticket stale after 5 min without refresh (the lock keeps the 3 h rule), creates no files with `touch -c`, prunes stale non-directories, ignores non-numeric names, checks the keeper's parent and traps HUP/QUIT/PIPE. The coordinator added the two optional nits: the keeper skips a tick when `ps` fails, and queue ids have no leading zero. A waiter frozen for more than 5 min (sleep, SIGSTOP) loses its place and re-queues; exclusion holds.
- **Transition.** Metal rows now measure per-MCS latency to completion; Metal gate flags stay advisory and `ab.jl` decides. Right after the merge `ab-base` moves to the merge commit (an older base would compare enqueue against completion timing), and live worktrees merge `monorepo` or call the main checkout's `tools/exclusive.sh` by absolute path (old-script waiters can starve). P6.0v3 follow-ups: normalise Metal flags by the run's median Metal ratio; add a throughput row timing k MCS per synchronize.

## D-091 P6.1a6: the layout protocol (2026-10-01, P6.1a6; amends D-057, D-075, D-082)

- **Surface** as written in the header of `lib/PottsModels/test/acceptance/p6_1a6_layout_protocol.jl` (frozen): `paint!(op::LayoutState, l, lat)` with opaque `op` and the accessors `new_cell!`, `assign!`, `owner`, `kindof`, `ncells`, `record!`; lattice queries `size`, `isperiodic`, `indomain`; `layout(l, x; report = true)`; `Tiling(partial = :skip | :clip)`; `splits = :warn | :allow`; `remake` on layers. `paint!(σ, kinds, l, lat)` and `layout_tally` are removed with no alias (D-028).
- **Coordinator rulings on the test author's open points.**
  - Report rows carry `type::Symbol` (`nameof` of the leaf layer's type) besides the six ROADMAP fields; more properties are allowed.
  - Under `partial = :clip` a region reaching past the lattice is clipped to region ∩ lattice; under `:skip` it still throws (D-057).
  - The accessors are public (`public`), not exported. `owner` must not collide with the DSL's `owner`/`owner′`: the implementer checks the `@potts_model` expansion and the exported names, and renames only if a collision is real (recorded here if so).
  - **Width check.** A composed layout carries no lattice, so `layout(akeeb_layout(; lattice = (99, 60)), (500, 300))` no longer throws: the 99-wide slab is painted and the rest stays medium. `runtests.jl`'s "wrong width" assertion becomes that documented behaviour; the 3D and "below the slab" assertions stay if the general layers still raise them, otherwise they move into `akeeb_layout`'s own argument check.
- **Re-freeze (D-060 style).** `p6_2a_akeeb_analysis.jl` and `p6_2a2_akeeb_inventory.jl` change only their API calls (`layout_tally` → `layout(…; report = true)`); expected values unchanged. New hashes: `1f6ef1aebf04c33c89de8632137818c8f8dd5c4bf18cc7c84d244ec5729f7462` and `d0e36abb98abc68a2f0cbbeb0087eab71a459f0e3c3f51d00b9052e156e5d513`.
- **Expected values.** The 16 Akeeb digests are today's (ec544d8) outputs: the port must reproduce Akeeb's layouts bit for bit.
- **Review and merge.** One round, approved. Beyond the spec: `record!(…; counted = painted)`; under `fraction`, `InsertUntil` reports `requested = counted`; `assign!`, `owner` and `indomain` take a `CartesianIndex`; `remake` of a custom layer or an overlay throws. No `owner` collision (the DSL's `owner` is a codegen key). `Logging` left PottsModels' deps. Painting is at parity or faster except 1×1 tiling (+1.4 ns per box of accessor overhead; accepted). Coordinator doc fixes: `paint!` docstring, `assign!` does not wrap, a delegating layer calls `record!` last.

## D-092 P6.0v2: ODE and `HostPhase` copy only the columns they use (2026-10-01, P6.0v2; coordinator; refines D-085)

- **Frozen acceptance** `lib/PottsModels/test/acceptance/p6_0v2_column_copies.jl`, wired into `test/gpu.jl` (`P60v2OnMetal`). On a device, the per-MCS (syncs, transfers, bytes) of an adaptive-ODE, a `HostPhase` and an `@link` fixture are steady, identical between fixtures that differ only in unused cell/model/site quantities and parameter tables, independent of lattice size where σ is not read, and at most columns read + 2 × columns written + 16 B (up to four 4-byte scalar read-backs; changing the slack needs a DECISIONS entry).
- **`HostPhase(f!; every = 1, reads = nothing, writes = nothing)`** (public, additive). Entries are `:σ` or cell-column names. `writes` columns are copied down and back; `reads` columns down only; `nothing` keeps the whole-state behaviour. An unknown name is an `ArgumentError` on every backend by the first MCS the phase runs. Leaves not declared are unspecified inside the body. Potts declares the reads and writes of its generated `@link`/`@unlink` phases. Model and site quantities are not declarable yet (no current host body needs them); P6.0z revisits the surface.
- **In scope:** parameter tables are not copied per MCS (adapt `p` once, or copy only the tables read; audit A3); the static domain mask is cached on the host rather than copied per MCS (audit A4/H3).
- **Review and merge.** Two rounds. Round 1 found that host phases had been handed a cached host copy of `p` (stale after an in-place parameter write; body writes lost on a device): round 2 passes the live `p` again and caches only the static domain mask. Sentinel tests pin the cell helpers' read sets and the scanned reads of adaptive phases. Writing a `reads`-only or undeclared leaf is undefined (documented). R4 is filed as P6.0v2b; the second, idle sync of an MCS with two adaptive phases goes to P6.0v3.
- **Not in this item:** audit R4 (custom-rule `refresh_frozen!` snapshot) moves to P6.0v1's lifecycle work if it touches the same path, else stays filed under P6.0v2 as untested follow-up; an adaptive group reading another group's column (`x__ode` scratch) is allowed by the bound but not tested.

## D-093 P6.0w: sub-stream seeds through a stable mixer (2026-10-01, P6.0w; coordinator; amends D-082)

- **Helper** (internal): `Potts._substream_seed(seed, stream) -> UInt64 = _splitmix64(_splitmix64(UInt64(seed)) ⊻ UInt64(CorePotts.stream_id(stream)))`, one standard SplitMix64 step each; the stream name goes through `stream_id` (FNV-1a), not `hash`. Pinned exactly so a seed gives the same state on every Julia version. Every seed derived from another seed uses it; arithmetic on a seed (`seed + k`) is rejected by the frozen source scan. A future `layer_rng(seed, stream)` wraps this helper.
- **Akeeb.** `akeeb_state`'s clocks move from `StableRNG(seed + 1)` to `StableRNG(_substream_seed(seed, :clock))`: each seed gives different clocks with the same law; σ and kinds are unchanged (the 16 P6.1a6 digests hold). The frozen `p6_2a2_akeeb_inventory.jl` clock oracle is re-frozen (D-060 style; only the oracle's stream changes). The `papers.jl` Akeeb band is revalidated with a fresh ensemble as in P6.2a2 (D-082), not re-baselined unless it fails (D-048).
- **Not in scope.** Top-level layer seeds (`Scattered`, `InsertUntil`, `VoronoiBall`) still pass `StableRNG(seed)` through, so layouts at consecutive top-level seeds stay draw-coupled (a property of StableRNG; mixing them would change every layout). Documented as a known limitation; P6.0z may revisit with `layer_rng`. Merks' `MersenneTwister` goes with P6.3d (D-087).
- **Review and merge.** One round. The seed re-pick in `mechanisms.jl` was replaced by a correct attribution (the coordinator): `@divide` resets both clocks, so `clock == 0` at a save marks exactly the cells that divided that MCS; every newly split cell is one of them (123 of 123 over seeds 1:30; the majority-of-sites check missed non-convex mothers whose sweep-gained sites go to the daughter). The guardrail ignores the one internal name `_substream_seed` until P6.0z's `layer_rng`. The p6_2a2 re-freeze also fixes a stale comment. Akeeb divisions over 80 seeds: mean 585.8, SD 18.7 (band 585.0 ± 3×16.4; no re-baseline, D-048).
- **Frozen acceptance** `p6_0w_substream_seeds.jl`: the helper, the source scan, decorrelation of first draws across consecutive seeds (with `seed + 1` as the failing control), and `akeeb_state` determinism and law.

## D-094 P6.1a7: `Scattered` overlap test on an occupancy mask (2026-10-01, P6.1a7; coordinator)

- **Frozen acceptance** `p6_1a7_scattered_mask.jl`: σ, kinds and the report row identical to a5a2819 over 26 cases × gap ∈ {0, 1, 2} × 5 seeds (2D closed and periodic on all or one axis, 3D, hex, edge regions where the gap dilation wraps, dense near-jam requests, the D-087 Merks request) and 3 layered cases; the jam error names the same failing box; the 10 000-draw limit is pinned from both sides.
- **Timing.** `layout(…)` as a whole (it sets up `record!`'s leaf context), min over runs after warm-up: 10⁴ cubes of 5³ at 200³ ≤ 50 ms, closed and fully periodic (the periodic bound goes beyond the ROADMAP line so the wrap has no slow path); time per box at 4·10⁴ squares (3000²) ≤ 2.5 × that at 4·10³ (949², same density). Each timed σ is checked against its digest.
- **Report `misses`.** `Scattered` still reports 0; rejected draws are documented in the case table only.
- **Review and merge.** One round, approved: 2·10⁶ random decisions and 10⁵ random layouts identical to the pairwise test; 10⁴ cubes of 5³ at 200³ in 17 ms (closed and periodic), per-box scaling 1.2.

## D-095 Early cut-over to GitHub Potts.jl (2026-10-01; user; overrides AUTONOMY §5's all-pass gate)

- **User decisions** (2026-10-01), relayed verbatim by the peer session and confirmed by the user in the coordinator chat ("Yes, all of it (Recommended)"; "Now, at current monorepo (Recommended)"): "we should force pr merge to Potts.jl , renaming the folder names to have the .jl suffix and lining up with the names"; merge style "PR, merge commit (Recommended)"; rename "Neither, follow SciML"; old repos "Now"; lab audience "Mixed"; docs online: "we want them online".
- **What happens.** The monorepo becomes `PraneethMerugu/Potts.jl` `main` through a PR merged at once with a merge commit (no CI wait, no force push; D-025 stands). The old `main` stays an ancestor (unrelated histories joined with `--allow-unrelated-histories`, keeping the monorepo tree). Package folders keep their names (`lib/CorePotts`, `lib/MakiePotts`, `lib/PottsModels`, SciML style); only the repository is Potts.jl. CorePotts.jl, MakiePotts.jl and PottsModels.jl are archived read-only with a README pointer, after every local branch was pushed as an `archive/*` or `legacy/*` tag.
- **Consequences.** The ROADMAP is not complete and there is no CI yet: later merges land on `main` through ordinary pushes or PRs, never force pushes. `docs/references/` (copyrighted PDFs) and author letters stay untracked. The docs deploy to GitHub Pages.

## D-096 P6.0v1: the lifecycle on the device (2026-10-01, P6.0v1; coordinator; implements D-089)

- **Re-freeze of `p6_0v_transfer_counters.jl`** (D-060 style): target (b) becomes 0 syncs / 0 transfers / 0 B per quiet lifecycle MCS (D-089); testset (c) reads lifecycle counts through `checkpoint(integ).stats` and drops the event-MCS lower bounds (a device-planned division may move nothing); `p60v_step_deltas` classifies a window as quiet from checkpoints around it, not per-step stats. Nothing else changes.
- **Frozen acceptance `p6_0v1_device_lifecycle.jl`** (wired into `test/gpu.jl` as `P60v1OnMetal`). On Metal: (i) every quiet lifecycle MCS of every published lifecycle model and of the fixtures costs 0/0/0; (ii) a plain-division event MCS costs 0/0/0 and is identical across lattice size, number of cell quantities and capacity; cluster and link event MCS are identical across lattice size (O(events); the device link graph stays P6.0v5 backlog); (iii) results match the CPU oracles (counts, kinds, generations, copied quantities, clusters, links, trackers recounted from σ), with daughters allowed to permute among the same lowest-first slots and deferral compared by counts; OpenVT agrees with the CPU in law over 24 seeds; (iv) `stats.lifecycle` and `stats.attempts` are exact at the read points — a save, `integ.u`/`current_state`, `checkpoint`, and the end of `solve!` — and may lag between them (not pinned for `reinit!`, `set_state!`, `merge`); (v) OpenVT and Akeeb make zero `Metal.wait_cmdbuf!` calls over 4 quiet MCS (Metal pinned 1.10.0), with a control that the wrapper counts a checkpoint's wait.
- **Review and merge.** Two rounds. Round 1: a `divide!` rule that links mother and daughter raced the newborn's link cleaning; the Int32 moment-scratch guard reported late and stuck. Round 2 approved: copies and link cleaning run before the rules (a barrier; 6 staged launches), a cell whose `m2[k,k]` exceeds `typemax(Int32)` is deferred on the device (counted as deferred, warned once per read point; it divides only on the CPU) with id allocation and holds still in lockstep with the host planner, and the first launch falls back fused → staged → host with one warning. `cluster_normal` contract on the device: `σ` is the cell-labelled σ, and `volume`/`anchor`/`m1`/`m2` hold the cluster's values at every index; a portable rule reads them at the root and not `σ` (documented in `Lifecycle`). Akeeb on Metal: `ab.jl` 0.695 against fd84ba91 (10 rounds). Merged with D-098's `side = 7` edit of `p6_0v_transfer_counters.jl`; `frozen.toml` lists that file under D-096. The same merge passes `side = 7` to the Merks fixture of `p6_0v1_device_lifecycle.jl` (D-098's 10² seeds no longer fit 6 cells in 32²; D-060 style, nothing else changes).

## D-097 Reproduction 09 shows replicate 1 as a video (2026-10-01; user; amends D-072)

- **User decision** (2026-10-01): "instead of pictures of the state, lets show videos in the docs"; asked whether to change the frozen `reproductions/09_cell_sorting.jl`: "Yes, apply the video change (Recommended)".
- **Change.** The "Snapshots of replicate 1" figure becomes a video: replicate 1 is re-solved with 100 log-spaced saves (same problem, `replica = prob.replica + 1`, the full build's start) and recorded with `record_potts`; an `@assert` checks that its last state equals the ensemble's replicate 1 at the last save time (saving does not change a run). The ensemble, every table, V-target and number are unchanged. Re-frozen (D-060 style; new hash in `frozen.toml`).

## D-098 Merks 2006 parameter set as the defaults (2026-10-01; user; implements D-050 M1, M2, M5 values)

- **User decision** (2026-10-01): asked what tomorrow's docs should do after the shipped defaults (A = 50, L = 30, 2 field substeps) lost the network the paper shows: "Also change defaults tonight".
- **Change.** `MerksVasculogenesis` defaults are the Merks et al. (2006) set in lattice units: V₀ = 100, λ = 50, λ_L = 5, L = 50 (paper text; `longcells.par` has 60), χ = 1000, T = 50, Dc = 0.75, σc = δc = 5.4·10⁻³ (α = ε = 1.8·10⁻⁴ s⁻¹ × 30 s), J = [0 20; 20 40], recommended solver `ExplicitEuler(substeps = 15, lower = 0.0)`; `merks_state` seeds 10² cells. A 500² run of 282 cells forms the paper's polygonal network by ~1000 MCS and holds it to 6000 MCS; the old defaults fragment. Remaining differences (docstring): hard connectivity veto vs the E₀ penalty; free walls vs a frozen J_cB = 100 border; zero-flux vs an absorbing c = 0 field boundary. The 2008 variant inherits these values; pass the 2008 values as keywords (the full split stays P6.3d).
- **Frozen acceptance** `merks_2006_defaults.jl`: the default values, and a network oracle (200², 100 cells, 3000 MCS, seeds 1–3: largest component ≥ 0.9 of endothelial sites and ≥ 3 lacunae; the old defaults passed explicitly stay < 0.7 per seed and < 0.5 on average).
- **Re-freeze (D-060 style).** `p6_0c_solver_placement.jl` and `p6_0v_transfer_counters.jl` pass `side = 7` to their small `merks_state` fixtures (10² seeds no longer fit their cell counts); nothing else changes.
- **Gate.** `merks_100` now seeds 25 cells of 10² (same ≈ 25 % cover) with 15 substeps; its CPU baselines are re-set to 286.4 / 287.9 ns/site (sequential / checkerboard, measured under the lock): the whole ≈ 3× is the 15 field substeps (≈ 16 ns/site each). At merge the Metal row measured 1.51× its old baseline, inside the common-mode band of the other Metal rows under load (1.32–1.89), so it was not re-baselined. **Correction (2026-10-02, P6.0v1 merge):** that reading was wrong. On an idle machine the row measured 4.06× (729.75 ns/site) while every other Metal row was 0.77–1.21, and `ab.jl` gives the same ≈ 1000 ns/site for the pre-P6.0v1 base, so the cost is the 15 substeps on Metal (per-substep device copies and launches, P6.0v3/P6.0v8), not load. `merks_100.metal` is re-baselined to 729.75. Faster field substeps are filed under P6.0v3.

- **Gate.** `merks_100` now seeds 25 cells of 10² (same ≈ 25 % cover) with 15 substeps; its CPU baselines are re-set to 286.4 / 287.9 ns/site (sequential / checkerboard, measured under the lock): the whole ≈ 3× is the 15 field substeps (≈ 16 ns/site each). At merge the Metal row measured 1.51× its old baseline, inside the common-mode band of the other Metal rows under load (1.32–1.89), so it was not re-baselined. Faster field substeps are filed under P6.0v3.

## D-099 P6.0aa: `:arc_or_pair` exempts a two-cell ring only without medium (2026-10-02, P6.0aa; coordinator, from the topology audit)

- **Rule.** `connectivity(k; rule = :arc_or_pair)` accepts a copy when the losing cell forms at most one arc on the target's ring, or when exactly two cells and no medium are on the ring (TST `ConnectivityPreservedP`, which the Act papers cite). Out-of-domain sites on a `Closed()` face are not medium. The old rule ignored medium and accepted copies at cell–cell–medium junctions that split cells.
- **Frozen acceptance** `p6_0aa_arc_or_pair_medium.jl`: hand-built rings on 12² Periodic and Closed lattices and `WortelAct(connected = true)`: the junction cases are refused, the no-medium pair, one-arc, three-cell and last-site controls are unchanged, a closed edge is not medium, and single-cell retractions equal an independent arc count. On the old code the junction and edge-medium cases fail and the controls pass.
- **Consequences.** `test/symbolic.jl` (~1792) and `mechanisms.jl` (~408) assert the old rule and are updated with the fix. Default `WortelAct` (`connected = false`) and every published gate are unaffected.
- **Review and merge.** One round, approved: `_owners`' out-of-domain sentinel (−1; engine σ is always `Int32`) leaves `ring_arcs`, `ring_cells` and `local_components` identical to before over ≈ 575k random proposals on square, hex, mixed-boundary and masked lattices; `ring_medium` matches an independent count; Metal suite and `WortelAct(connected = true)` agree with the CPU. Splits in multicell `WortelAct(connected = true)` runs (adhering cells, J_cc = 10): 167 → 7 over 12 seeds × 1000 MCS (sequential), 9 → 1 (checkerboard); no speed change. **Closed edges differ from TST:** TST pushes its frame value (σ = −1) as a distinct cell, so old cell + other cell + frame with ≥ 2 arcs is refused there and accepted here, and old cell + frame alone with ≥ 2 arcs is accepted there and refused here. The frozen test pins this file's reading (out-of-domain is neither medium nor a cell); the docstring states the difference; P6.0ae decides whether to count the frame as a cell. TST also applies the rule as a ΔH penalty (`conn_diss`, default 2000), not a veto — the E₀ drive of P6.3a. The exported `ring_*` functions assume a signed σ (an unsigned array would wrap the sentinel); the engine never passes one.

## D-100 P6.0ad: `Barker` carries its offset (2026-10-02, P6.0ad; coordinator)

- **Law.** `Barker(; offset = 0)` (and `Barker(offset)`) applies the offset as Metropolis does, as a shift of ΔH: with `x = ΔH − offset`, accept with probability `1/(1 + e^{x/T})` for `T > 0`; at `T ≤ 0` accept if `x < 0`, and a tie `x == 0` with probability ½ — so at `T ≤ 0` the two laws coincide for every offset, as the manual states. `@sweep Barker(; offset)` and `SequentialCPM`/`CheckerboardCPM(; acceptance = Barker(; offset))` carry it; before, the offset was accepted and silently dropped. `offset = 0` is today's Barker bit for bit.
- **Frozen acceptance** `p6_0ad_barker_offset.jl`: exact thresholds at 7 (ΔH, T, δ) points in Float64 and Float32, the T ≤ 0 equality with Metropolis, the offset reaching the law through `@sweep` and the algorithm keyword, trajectories equal to a reference law and shifted in the right direction on both algorithms, and `offset = 0` equal to the old law.
- **Device.** Like Metropolis, a `Barker{Float64}` is narrowed to the device float type off the CPU.
- **Review and merge.** One round, approved: a brute-force grid in Float64 and Float32 (ΔH, T over ±0, ±Inf, NaN, extremes; offsets 0, ±1, 2.5, 10³⁰) matches the reference with 0 mismatches, `offset = 0` is bit-identical to the old law and Barker equals Metropolis at T ≤ 0 for every offset; `accept` and the warm sweep allocate nothing for `Barker{Int}`, `{Float32}`, `{Float64}`; on Metal a Float64 offset is narrowed to `Barker{Float32}`, and CPU and Metal agree in law over 16 seeds. Coordinator nits: the manual's detailed-balance sentence holds without an offset; AUDIT note updated.

## D-101 P6.0v3 + P6.0v8: no GPU wait in a quiet MCS; launch fusion (2026-10-02, P6.0v3; coordinator, from the P6.0v audit)

Amended by D-315: a coupled steady field group may wait on the GPU once per dot product; every other field path keeps the no-wait rule.

- **Targets.** On Metal, a quiet MCS of every gate model (Graner–Glazier 72, Wortel Act 100, Merks 100 with 15 substeps, OpenVT 100, Akeeb 99×60) makes 0 counted syncs, 0 transfers, 0 B and 0 actual GPU waits (`Metal.wait_cmdbuf!` wrapped). Every device→device copy in the step path (field substeps, generated copy phases) waits 0 times, whatever the substep count (today 2 per copy: Merks makes 30 waits per MCS). Launches per quiet MCS fall within [floor, bound] from audit §8.1/§10/§11: GG 8, Wortel ≤ 33 (≥ 32), Merks ≤ 38 (≥ 23), OpenVT 9 and Akeeb 13 (a model cell phase fused into the lifecycle kernel, F1; today 10 and 14). Two consecutive adaptive-ODE host phases make one sync, not two.
- **Invariants.** Results unchanged: CPU bitwise against explicit-Euler and swap oracles and recorded Merks digests (32², 15 substeps, seed 7); Metal bitwise equal to the CPU Float32 run; no Float64 in the Float32 builds' parameters, state, context or kernel functions on Metal.
- **Frozen acceptance** `p6_0v3_launch_fusion.jl` (wired into `test/gpu.jl` as `P60v3OnMetal`). On the base: Merks waits, the copy-wait fixtures, OpenVT and Akeeb launch counts and the two-adaptive-phase sync fail; every control passes.
- **Implementation.** `_device_copy!`/`_device_fill!` KA kernels on a device (Base calls on the CPU) for field substeps, `CopyPhase`, `CellReduce` and `ContactPhase`; a public `Lifecycle(…; before)` hook runs the model's last after-MCS cell update in the trigger's work item when Potts proves (`_reads_own_only`, `src/codegen.jl`) that the trigger reads that update's written columns only at its own cell, else the update stays its own launch; an adaptive-ODE host phase directly after another skips its sync (the first ends with its uploads); T3's `fill!` replaced by two count slots alternating by round, the trigger zeroing the next one; wrapping conversions where a bound holds. X4 (typed literals in generated code) is deferred: it would change every model's fingerprint.
- **Review and merge.** One round, approved: fused runs bitwise equal to an unfused twin on Metal and CPU (OpenVT, Akeeb, `Every(2)`, every fallback form, a mid-run state callback, `reinit!`, checkpoint resume; 252 comparisons), no false positive found for `_reads_own_only`, the skipped sync safe with a device phase between two adaptive phases. A/B on Metal: Merks 0.188 (≈ 980 → 200 ns/site), Wortel neutral (0.998 reversed); CPU unchanged (OpenVT 0.996). Notes: `generated_code` lists the unfused phases; the host trigger now wraps its result with `% Int32` (a hand-written CPU trigger must return an integer); empty copies and fills launch nothing (coordinator).

## D-102 P6.0y: the automatic explicit-Euler substep count keeps a margin and counts linear reaction (2026-10-02, P6.0y; coordinator)

- **Criterion.** Explicit Euler with substep τ = dt/n multiplies a Fourier mode by g = 1 + τ(Dμ − k); the checkerboard mode has μ = −Σ_d 4/h_d². With Λ = D·Σ4/h² + k and ρ = τΛ, every mode is stable iff ρ ≤ 2. The old count `ceil(dt·D·Σ2/h²)` reaches ρ = 2 exactly (the checkerboard never damps) and ignores reaction, so diffusion with decay blows up (e.g. 2D, D = 0.5, k = 0.2: ×1.21 per MCS).
- **Requirement.** The automatic count (`ExplicitEuler()` without `substeps`) satisfies (M) ρ ≤ 1.8 (|g| ≤ 0.8 per substep), (K) Λ includes a bound on |∂f/∂c| of the field's linear reaction (`−k c` and an indicator-weighted `−k c (kind == medium)` both bound by k), and (C) n ≤ max(1, ceil(dt·Λ)) (no more than the ρ ≤ 1 count; performance over exactness). An explicit `substeps = n` stays a minimum as today; counts above the new automatic count keep their values bit for bit (Merks' 15 included).
- **Frozen acceptance** `p6_0y_stable_substeps.jl`: the count is read from the dynamics (the smooth mode's measured factor) on 1D/2D/3D periodic DSL models, and the field must match the closed-form two-mode solution; pure diffusion over 72 (D, dt, h) points, five diffusion–decay cases (uniform and matrix-only), a live-cell fixture whose L2 norm must not grow, and bit patterns for explicit counts and Merks. Model fingerprints are not pinned (the substep function is rewritten). On the base, (M) and the decay cases fail; explicit counts pass.
- **Implementation.** `stable_substeps(D, dt, h, k) = max(1, ceil(dt·(D·Σ4/h² + k)/1.8))`, recomputed from the live parameters each MCS (host only, allocation-free); k bounds |∂f/∂c| of the reaction (Δ of the field itself replaced by L; other fields' Δ are frozen during this field's step and count as sources) via `Symbolics.derivative` and an interval-style `_abs_bound`: parameters by `abs`, comparisons and `rand()` by 1, kind tables by their live max |entry|, `ifelse` by its larger branch. A reaction whose rate depends on state (nonlinear in c, `mcs`, another variable) counts k = 0 with a build-time warning unless `substeps` is given; a negative diffusion coefficient warns (anti-diffusion is ill-posed). Fields without Δ also get a count.
- **Review and merge.** Three rounds. Round 1: `rand()` in a reaction no longer built; per-kind decay fell back to k = 0. Round 2: a cross-diffusion term `−Dx·Δ(u)` cancelled the field's own coefficient (n = 1, 2·10¹⁴; also on the base). Round 3 approved: no silent unsound case found across sign changes under `remake`, indicators, `ifelse`, kind tables, helpers and nested forms; Merks (explicit 15) and every docs example unchanged; bare `ExplicitEuler()` on Merks 3 → 4. **Merge re-freeze (D-060 style):** the substep function is part of a field model's fingerprint, so Merks' fingerprint changes (0x0febe8d2ccb7e62c → 0xe8c37fa651d985f6); `p6_0x_gather_ode_alloc.jl` pins it and is re-recorded for that one constant, listed under D-102.

## D-103 P6.0x: a gather in a cell-ODE rate allocates nothing (2026-10-02, P6.0x; coordinator)

- **Problem.** A cell ODE whose rate contains a site-neighbourhood gather (`sum(volume[owner[n]] for n in Moore(1)(42))`, a conditioned `maximum` over neighbours, a `count` over a `@relations` ring) allocates 480–1472 B per warm MCS with the fixed-step solvers. Inference is concrete; the bytes come from building and passing the `rhs` closure, which holds heap references (272 B per cell per call), not from dynamic dispatch as the ROADMAP row guessed.
- **Frozen acceptance** `p6_0x_gather_ode_alloc.jl`: zero warm bytes per `step!` for three gather shapes × Float64/Float32 × `ExplicitEuler()`, `ExplicitEuler(substeps = 4)`, `RK4()` × `SequentialCPM`/`CheckerboardCPM`; no-gather controls zero today; final values bitwise unchanged over 10 MCS (including `Adaptive(Rodas5P())`); fingerprints of models without a gather unchanged (two fixtures and four published models). Adaptive solves allocate with or without a gather and are not targeted.
- **Implementation.** For a fixed-step ODE system whose rates contain a gather, each rate evaluation (Euler's stage, RK4's four) is written out in place instead of calling the per-cell `rhs` closure (`_ode_expand`, `src/codegen.jl`); other systems keep the closure, so their generated code and fingerprints are unchanged.
- **Review and merge.** Two findings, resolved by the coordinator without a code change. (1) The cause is the closure itself, not the gather: inside a RuntimeGeneratedFunction, Julia 1.12 lowers it to an opaque closure that is built on every call whenever the rate is not inlined. Rates without a gather allocate too (a Hill gene circuit 128–576 B per MCS, a 5-level `ifelse` chain 544 B, a 16-term sum 320 B, model ODEs with population folds 240–640 B), and the same rates **fail to compile on Metal** (`jl_new_opaque_closure_jlcall`). Forcing expansion fixes all of them bitwise, but changes the fingerprints this file pins, so it is P6.0ag under a new decision. (2) This change also fixes Metal compilation for gather ODEs (every gather fixture failed at the base; now bitwise equal to the CPU Float32 run). Bitwise equality held over 204 adversarial runs (names colliding with generated locals, nested and multiple gathers, model ODEs); first-solve time unchanged; RK4 cell-phase code grows ≈ 10× in LLVM lines for a three-ODE, four-gather model.

## D-104 P6.0ag: every fixed-step ODE system is expanded in place (2026-10-02, P6.0ag; coordinator, from the D-103 review)

- **Problem.** Any fixed-step ODE rate the compiler does not inline goes through a per-cell `rhs` opaque closure built on every call: 48–640 B per warm MCS on the CPU and a Metal compile failure (`jl_new_opaque_closure_jlcall`), with or without a gather — a Hill gene circuit, a 5-level `ifelse` chain, a 16-term sum, a population fold, at cell and model scope.
- **Change.** Every fixed-step system (cell and model ODEs) is expanded in place, as D-103 does for gather systems. Fingerprints of models with ODEs change by design; `p6_0x_gather_ode_alloc.jl`'s fingerprint pins for its no-gather fixtures are re-recorded (D-060 style, nothing else changes); models without an ODE keep theirs.
- **Frozen acceptance** `p6_0ag_ode_expand_all.jl` (wired as `P60agOnMetal`): zero warm bytes for 8 shapes × Float64/Float32 × `ExplicitEuler()`, `ExplicitEuler(substeps = 4)`, `RK4()` × both algorithms; on Metal every shape compiles, runs and equals the CPU Float32 run bitwise, except the Hill shapes within 4 ulp (the device's `x^4`, `exp`, `sin` differ by 1–3 ulp from the CPU's); CPU values bitwise unchanged (96 values); GranerGlazier and Merks fingerprints unchanged; a gather ODE and plain controls on Metal. On the base 92 of 96 allocation targets and all 24 Metal targets fail.

## D-105 Generated sums are ordered by build-dependent hashes; P6.0ag's model-scope pins within 8 ulp (2026-10-03; coordinator, from the P6.0ag implementation; amends D-104)

- **Finding.** Symbolics orders the terms of a sum by hashes that differ between package builds (`_commutative_order!` already sorts `+`/`*` operands for fingerprints for this reason, but not in the generated code). So the generated arithmetic of a rate with several terms can change order after a rebuild of identical source, and its floating-point result by a few ulp. Observed: `p6_0ag_ode_expand_all.jl` item 3 failed by 1–3 ulp on its model-scope shapes (population folds plus long sums), with the failing set moving between rebuilds (5 → 1 cases), and the code before the change failed it too. Within one build, results are deterministic.
- **Re-freeze (D-060 style).** Item 3 compares model-scope shapes within `rtol = 8eps(T)`; cell-scope shapes stay bitwise. Nothing else changes; `frozen.toml` lists the file under D-105.
- **Follow-up.** P6.0ah: make the generated term order canonical (sort commutative operands in `lower`/codegen as the fingerprint does), so results are bitwise reproducible across builds; then the tolerance can return to bitwise.
- **Review (P6.0ag, approved).** Cause confirmed and sharpened: the hashes of Potts-registered operators (`population`, `gather`, `at`) change with each package build's module id, and Symbolics orders terms by them; Base operators (`sin`, `exp`) hash stably. So the scope is "rates with Potts-registered operators", at cell or model scope — not "model scope": across two builds of identical source, 13 of 188 models' raw generated code differed (all identical after `_commutative_order!`) and 37 of 752 results moved by a few ulp, including the cell-scope `P60nMixed`. The p6_0ag cell shapes happen to use only Base operators, so item 3 stays sound. Other frozen bitwise pins on ≥ 3-term rates with those operators are latent cross-build flakes until P6.0ah. The generated code's operand order also varies between calls within one session (two-operand swaps only, exact in floating point; results matched 752/752 within a build). Closure removal is safe (752/752 bitwise with forced expansion on the base); Metal suite completes; "every GPU wait is counted" passes 21/21 (the "Broken" seen was a `@test_skip` without Metal).
- **Merge with P6.0y.** P6.0y changed Merks' fingerprint (D-102); both `p6_0x_gather_ode_alloc.jl` (now listed under D-104, carrying both its D-104 and D-102 re-records) and this file's Merks pin (item 5) are re-recorded to 0xe8c37fa651d985f6 (D-060 style).

## D-106 P6.1e: `graner_glazier_aggregate`'s default margin is 60 sites (2026-10-03, P6.1e; coordinator, from the paper run)

- **Change.** The default empty margin around the aggregate becomes 60 sites (was 10) on the same periodic lattice, sized `L = 2⌈√(40n/π)⌉ + 1 + 2·margin`. A 10-site margin lets a long sorting run drift onto the lattice edge and across the seam (n = 200: at 22 800 MCS for one seed) and, in the 10⁴-paper-MCS paper run, join its periodic image; the paper run already passes `margin = 60`. Explicit `margin = m` is unchanged bit for bit. This is a geometry default, not model science (D-050 is silent on the margin; the paper does not state its boundary).
- **Frozen acceptance** `p6_1e_gg_margin.jl`: default margin ≥ 60 measured from σ and constant in n (n ∈ 50, 200, 1000 × 3 seeds), default = explicit `margin = M` bitwise; explicit margins 10 and 60 match digests recorded on b011b772; a 25 000-MCS run at the default never puts a cell on the outermost rows/columns, with a margin-10 control that does. The frozen `p6_1b2_gg_aggregate.jl` builds at the default; its 12 assertions pass with margin 60 (checked by shim), and it is not re-frozen.
- **Cost.** Default lattices grow (n = 1000: 247² → 347²); non-frozen tests that only need a small aggregate pass `margin` explicitly. Reproduction 09's full build passes `MARGIN = 10` explicitly and is unaffected; whether its 1000-cell replicates reach the edge is a question for P6.1b.
- **Review and merge.** A four-file change (default, docstring with the side formula and the reason, two non-frozen tests, the GG page); reviewed by the coordinator. Frozen P6.1e 92/92 and P6.1b2 12/12; PottsModels, Potts and docs exit 0; reproduction 09's reduced build unaffected (its default-margin start only feeds area statistics, 0.028 s).

## D-107 P6.0ah: generated code does not depend on operator hashes (2026-10-03, P6.0ah; coordinator, from D-105)

Amended by D-257 (item 1): field terms are lowered by LatticePDE to the LatticeFields IR, and their part of the fingerprint is the printed IR, which names operators and never hashes them; the rule still covers the generated CPM code.

- **Requirement.** The generated code of every rate, update and energy is a function of the model alone: the order of commutative operands and the numbering of hoisted population folds (`__odepop1`, …) must not depend on any hash (Potts-registered operators' hashes change per package build; Base functions' could change too). Results are then bitwise identical across package builds, repeated builds in one session, and calls of `generated_code`. Values may move once by a few ulp from today's order; fingerprints of models that hoist two or more folds may change once.
- **Frozen acceptance** `p6_0ah_canonical_term_order.jl`: simulates another build in one process by salting `Base.hash` for `population`, `gather`, `at`, `at2`, `sin`, `cos`, `exp` (inert at salt 0; a negative control shows a salt reorders a sum); requires `generated_code` identical under salts 1–4 and over repeated builds, fingerprints and RK4 states bitwise identical under salts, GranerGlazier/Merks/`P60ahAt` fingerprints unchanged; an opt-in cross-build check (`POTTS_CROSSBUILD=1`, two processes with fresh depots, ≈ 3.5 min) compares code and results of two real builds. On the base: 162/192 code comparisons, 32/128 result comparisons and the repeated-build check fail; cross-build 48/96 entries differ.
- **After merge.** Item 3 of `p6_0ag_ode_expand_all.jl` can return to bitwise (a D-060-style re-freeze under this decision, in the same merge if the values are recorded from the canonical order).
- **Implementation.** One canonical pass in `lower`: the operands of a Symbolics sum or product are lowered and sorted by their generated code text (`_code_key`, memoised per expression so nesting stays linear); hoisted folds, gather relations and integral names are numbered by `_symkey`, a printed form with sorted operands whose ties are broken by the bound variables' names (model-deterministic: `_GATHER_COUNT`, reset per build, counts in source order). A fold inside `integral(...)` stays inside it (the integral of a fold failed to build, also on the base). Item 3 of `p6_0ag_ode_expand_all.jl` is bitwise again (96 values re-recorded; 11 moved by ≤ 2 ulp); no pinned fingerprint changed; integral tracker names changed (internal; old checkpoints are refused by the fingerprint check).
- **Review and merge.** Two rounds. Round 1: equal folds over different bound variables tied in the key, so their numbering still followed hash order; keys were quadratic in nesting depth. Round 2 approved: a 211-model salt sweep over Potts operators, Base math and `+ * - / ^` gives identical code except one constant printed `39`/`39.0` when Base arithmetic hashes are salted (matters only if those change, e.g. across Julia versions); real cross-build 100/100 and 506/506; names deterministic under `@extend`, `extend`, re-evaluation, builds inside functions and `remake`. Build cost: published models unchanged, flat 400-term sums 1.5× in `generated_code` (problem build still 5–7× faster than the base). Follow-ups: P6.0ai (an integral of a fold re-evaluates the fold at every site: 150× at 400², 1600 cells), P6.0aj (concurrent model builds on threads are not deterministic: `_GATHER_COUNT` is a shared global; predates this item).

## D-108 P6.0af: the device lifecycle's mid-sequence handover; `generated_code` shows fusion (2026-10-03, P6.0af; coordinator, from the D-101 review)

- **Handover.** When the staged device form fails after some of its kernels were enqueued (k = 1: the trigger with the fused `before`; k = 2: also the planner), the host planner takes the MCS without re-running `before` and without counting this MCS's divisions twice. Today k = 2 double-counts (Akeeb 85 vs 72 divisions: the planner kernel already added them to `dv.acc`). Test-only hook `CorePotts._STAGED_FAULT_AFTER = Ref(0)`: with k > 0, the staged form's first launch enqueues k kernels and then throws as if the next launch failed (once per integrator). A failure after the partition kernel (k ≥ 3) would hand a modified state to the host planner; the implementer either makes every kernel of a form launchable before any is enqueued (so a launch failure can only occur at k = 0) or documents why k ≥ 3 cannot happen.
- **`generated_code`.** Gains `lifecycle`: `nothing` without divisions, else a NamedTuple with at least `trigger` and `before`; when fused, the update is in `lifecycle.before` and not in `phases`; fingerprints unchanged.
- **Frozen acceptance** `p6_0af_lifecycle_followups.jl` (wired as `P60afOnMetal`): k ∈ (1, 2) on a counter fixture (also `Every(2)`), OpenVT 60² and Akeeb 60×40, seeds 1–2, fused+fault = unfused+fault bitwise and = an unfaulted device run in σ and every column except `anchor`/`m1`/`m2` (trackers checked against a recount from σ), equal division counts, a negative control that re-runs `before`; a Metal variant; `generated_code` for fused and unfusable models with pinned fingerprints. On the base: the hook is missing and (b) fails; with the hook emulated, only the k = 2 division count fails.
- **X4** (typed literals) stays deferred in the row.
- **Review and merge.** Two rounds. Round 1 approved with notes: a launch failure after the partition kernel (which writes σ) would have handed a partly divided state to the host planner; that failure is now rethrown (`_StagedFailedMidway`, CorePotts test with k = 3) and k ≤ 2 still hands over; the compile-on-empty-range comment names it a backend property (verified on Metal.jl 1.10, from source for CUDA.jl); the handover MCS counts its enqueued kernels in `stats.launches`.

## D-109 P6.0aj: a model build keeps its state per build (2026-10-03, P6.0aj; coordinator, from the D-107 review)

- **Requirement.** A `@potts_model` constructor's build state belongs to that build: the bound-variable and draw counter (`_GATHER_COUNT`), the lattice dimension read by `centroid()`/`displacement(c)` (`_DIM`) and the `@extend` nesting depth (`_NESTING`), task-local or carried in the macro's build state, so builds on several threads, or tasks that yield mid-build, cannot reset or share each other's numbering. A nested `@extend` base still continues the outer model's numbering. Bound-variable names and draw numbers are then a function of the model's source alone. The scope is wider than the row's `_GATHER_COUNT`: the test author found that a shared `_DIM` makes concurrent `centroid()` builds throw, which the row's accept line (same code as built serially) covers.
- **Frozen acceptance** `p6_0aj_concurrent_builds.jl` (freeze 7cf0cdab): models built as tasks (4 × 20, with mid-build `yield()`) and under `Threads.@threads` (4 × 32; meaningful with `julia -t 4`, as PottsModels is tested) match a serial build in every `generated_code` expression, the problem fingerprint and the set of bound names, with no name reused within a model and no build error; WortelAct (both), AkeebInvasion, GranerGlazier, Merks and fixtures with gathers, folds, `rand()`, `centroid()` and a nested `@extend`. On 2f54c1e9 the task part fails every round on 1 thread (12/20 differ) and both parts on 4 threads.
- **Review and merge.** Two rounds. Round 1 approved: 225 systems' serial generated code identical to 2f54c1e9; `@extend` chains, builds that throw and models built inside a body checked. Round 2 (from a round-1 note, a defect already on the base): a model built inside an `@extend` base's body reused the shared state and reset its lattice dimension; the nesting depth became a one-shot flag set just before the base's constructor (its arguments evaluated first), so only the base continues the outer build. The build state is a `ScopedValue` (task-local outside a constructor, which user code cannot reach).

## D-110 P6.0ai: population folds inside `integral` are hoisted (2026-10-03, P6.0ai; coordinator, from the D-107 review)

- **Requirement.** In `integral(expr)`, a population fold that reads neither the enclosing cell nor the site is computed once per MCS in a model-scope slot, as `_hoist_populations` does outside integrals, instead of at every site of every tracker. The tracker is named after the operand with the slot substituted, and the name stays canonical (D-107). Folds that read the site, in their body or their condition, stay per site. Results may change only by rounding.
- **Frozen acceptance** `p6_0ai_integral_fold_hoist.jl` (freeze aaa8dcf8): 200², 400 cells, a site field `w`, two trackers holding three folds; the unfactored and hand-factored models give equal σ and tracker values (1e-12 relative, matching a per-cell oracle) over 10 MCS on Sequential and Checkerboard, and cost within 1.2× per warm MCS (Sequential; minimum of 5-step samples over 10 alternating rounds; best of 3 attempts); the unfactored model's code, fingerprint and column names are unchanged under the P6.0ah salts and repeated builds. Negative control: three site-reading folds (40², 16 cells) match their per-site oracles. A fold that reads the enclosing cell cannot be written in the DSL today. On 2f54c1e9 the cost ratio is 22× idle (28.8 vs 1.27 ms), everything else passes.
- **Review and merge.** Two rounds. Round 1: the hoist correct on CPU and Metal (staleness, gated readers, `Pre`, nested folds, `sites`, division, checkpoints; 79 of 81 systems' generated code byte-identical to 2f54c1e9, the other two hoisted by design); should-fix: observed integrals wrote the slots of the observed state, and three refresh points had no test. Round 2: `_fresh_integrals` copies the slots; a test per refresh point (each fails with its slot phase removed) and a Metal test. Only outermost folds are candidates: a site-independent fold nested inside a site-reading fold, and a fold drawing `rand()` (a fresh draw per site), stay per site; slots are named by content (`__ifold_<hash>`). Merge: the gate's Metal Merks row read 1.04 over 8 rounds; the implementer showed identical source in two checkouts differs by up to ±4% on Metal (per-checkout compiled caches, rebuilt often in the shared depot), removed the one runtime-visible addition (a `_Seq` phase wrapper) so models without a fold in an integral get exactly the base's phases and types, and later A/B gave Merks 0.944, GG 0.978, Wortel 0.974. Checkpoints of models with a fold inside an integral written before this change fail with the fingerprint-mismatch error.

## D-111 P6.0ab: kind tables from parameters; `observe` by name (2026-10-03, P6.0ab; coordinator, from the docs authors' reports)

- **Kind tables.** A kind-table default (`J[kind, kind] = …`, `V₀[kind] = …`) may have entries that are expressions of other parameters. It is evaluated like a scalar computed default (`V₀ = 2A₀`): at problem build from the operating-point and default values, and again by `remake(prob; p)` and the integrator setters (`setp`, `integ.ps[x] = v`) whenever the table itself is not set explicitly; an explicit value overrides the expression. Values are converted to the problem's scalar type, so the parameter type and the compiled code do not change. A contact table built this way is checked for symmetry on its values (`ArgumentError`).
- **`observe` by name.** `observe(prob_or_sol, name::Symbol)` resolves `name` to the model's quantity of that name (`@observed`, declared variable, built-in or parameter) and equals `observe` on that quantity; an unknown name raises an `ArgumentError` that names it.
- **Frozen acceptance** `p6_0ab_api_defects.jl` (freeze e9825717): hand-computed energies for the defaults, after `remake`, a constructor keyword and an integrator setter; equality with a twin written in numbers; observe by Symbol on `sol` and `prob` for an `@observed`, a cell variable, a built-in and a parameter; negative controls (asymmetric table, unknown name).
- **Review and merge.** Two rounds. Round 1: code correct (chains, mixed entries, Float32 kept, operating point/keyword/`remake`/setters, checkpoints, fingerprints of every PottsModels system unchanged; `observe` by name through divisions and component names); should-fix: the docs said an explicit table "keeps" its numbers, but any later change of another parameter re-derives it (the rule for scalar computed defaults too, already so on the base). Round 2 documents that, the declaration order, and `observe`'s resolution order (variable or `@observed`, built-in, parameter), and the unknown-name error points to a vector quantity's components and to `sol.t`. Follow-ups P6.0ak (re-derive only on a change of an input) and P6.0al (one name in two categories).

## D-112 P6.0ak: explicit parameter values survive unrelated changes (2026-10-03, P6.0ak; coordinator, from the D-111 review; amends D-111)

Amended by D-312: computed parameters are read-only and follow their inputs, so an explicit value of a computed parameter can no longer be given, and "an explicit value survives unrelated changes" is withdrawn.

- **Rule.** A *change* is the set of parameters named by one `remake(prob; p = map)` or one integrator setter (`integ.ps[x] = v`, `setp`). A computed parameter (a scalar default that is an expression of parameters, or a kind table with expression entries) is re-derived by a change iff it is not named in the change and one of its expression's inputs is named in the change or is re-derived by it (transitively). Every other parameter keeps its current value, so an explicit value (from `remake`, a setter or the operating point) survives every change that does not touch its inputs; a change of an input re-derives it and overrides the explicit value (give it again in the same change to keep it). In a chain α → β = 2α → γ = β + 1, a change of α re-derives β and γ even when β was explicit; a change of β re-derives γ; an unrelated change touches neither. A parameter object given whole (`remake(prob; p = ck.p)`) sets every value. Problem build is unchanged; values keep the problem's scalar type. Amends D-111's "whenever the table itself is not set explicitly" and the parameters page.
- **Stateless.** A computed parameter never set explicitly always equals its expression under this rule, so no per-parameter flag is needed: the result depends only on the current values and the change.
- **Frozen acceptance** `p6_0ak_explicit_parameters.jl` (freeze e8e894e1): hand-computed energies and values on a two-cell fixture for explicit tables and scalars under unrelated and input changes, through `remake`, setters, the operating point, a checkpoint (`remake(prob; p = ck.p)` and continuation) and Float32, with chains through a scalar and a table; negative controls (input changes re-derive, computed defaults follow their inputs, asymmetric/unknown/mis-sized values rejected, the source problem unchanged). On eee2dec3: 36 of 92 fail, each a kept value re-derived.
- **Review and merge.** Two rounds. Round 1: the rule correct (vector inputs, chains, `@extend`, key types, ensembles, checkpoints); should-fix: a `setp` with several names was applied one name at a time, so its result depended on the order. Round 2: a CorePotts hook `set_parameters` and a batched `ParameterSetter` (`SII.setp` with a list on an integrator, problem, function or model description) make such a list one change, validated all-or-nothing; an unknown name is an `ArgumentError` when the setter is built. Unrelated changes are 2–3× faster (early return), input changes ~12% slower (input scan). Follow-ups P6.0ap.

## D-113 P6.0al: one name, one category (2026-10-03, P6.0al; coordinator, from the D-111 review)

- **Context.** `@potts_model` already rejects a second declaration of a name in another category within one model (`_declare!`), but `extend` merged by name only within each category, so a base parameter `x` and an extension variable `x(cell)` coexisted (`observe`/`getu` returned the variable, `lookup` the parameter), and a component's namespaced quantity (`clk₊yy`) could coexist with a parameter of that name.
- **Rule.** Kinds, parameters (vectors by their vector name), variables (all scopes), observed quantities, relations, relationships and components share one namespace. A name in two categories is rejected when the `PottsSystem` is built (next to `_check_primed_names`), whether it came from one model, `@extend`, `extend` or a programmatic build, with an `ArgumentError` naming the name and both categories; a component's namespaced quantities are claimed too (rejected by `mtkcompile` at the latest). Redeclaring a name in its own category stays an override in which the extension wins (parameter defaults, variables, observed quantities, relations, extended kinds). `lookup`, `observe` and `getu` then agree on every name.
- **Frozen acceptance** `p6_0al_name_categories.jl` (freeze 5cd60580): 19 cross-category clashes (through `@extend`, `extend` in both orders, a programmatic `PottsSystem`, component names) rejected with the right message; same-category overrides and every PottsModels system still build; the five within-model rejections of today as regression guards. On eee2dec3 the 19 are accepted silently.
- **Review and merge.** Three rounds. Round 1: vector component names (`bias_1`) were not claimed, so a base vector parameter and an extension variable `bias_1` disagreed between `lookup` and `observe`. Round 2: component names claimed, a scalar named like a component is a clash even in its own category, the base side named in the message; `extend` now replaces a vector as a whole. Round 3: a shorter override vector would drop elements the base still reads (an internal `FieldError` at `solve`), so an extension's vector may be longer than the base's, not shorter. `@structural_parameters` stay outside the namespace (constructor keywords, never looked up by name).

## D-114 P6.0am: an `@extend`-bound name redeclared keeps its own default (2026-10-03, P6.0am; coordinator, from the P6.0al test author)

- **Context.** `@extend λ = base = Base()` assigns the base's symbolic `λ` to the constructor's local `λ`, which is also the constructor keyword `λ = nothing`; a redeclaration `@parameters λ = 3.0` then reads `λ === nothing ? 3.0 : λ` and takes the base's symbol as its default, so `PottsProblem` throws "does not reduce to numbers". The same holds for kind tables, and a keyword `Ext(; λ = 5)` is overwritten by the binding.
- **Rule.** Binding a base name never changes what a redeclaration means (D-113: the extension wins). A redeclared parameter or kind table takes the extension's default unless a constructor keyword is given; a redeclared variable takes the extension's default; a bound name that is not redeclared keeps the base's value (including values passed to the base call). A computed default that reads a bound name reads the model's one value of that name — the base's if not redeclared, the extension's (or its keyword's) if it is, regardless of declaration order — and is re-derived as usual (D-112).
- **Frozen acceptance** `p6_0am_extend_bound_override.jl` (freeze e2214d70): 62 tests with hand-computed energies; on a1c3ed57, 34 fail ("does not reduce to numbers" or a symbolic default); controls (unbound `@extend`, the base, a binding without redeclaration) pass.
- **Review and merge.** One round, approved (two `@extend`s binding one name, chains C→B→A with redeclarations, models in modules, `let` and functions, unusual names, computed defaults; fingerprints of the PottsModels systems unchanged). Follow-ups before merge: a regression test for a redeclared bound vector parameter, and declared names may not start with `#` (they would collide with the hidden keyword locals). A keyword for a bound name the extension does not redeclare stays a `MethodError` (overrides go through the base call).

## D-115 P6.0an: `remake` with a NamedTuple (2026-10-03, P6.0an; coordinator, from the D-112 review)

Amended by D-312: a whole parameter object given to `remake` contributes its base values, and its computed values are derived again.

- **Context.** `remake(prob; p = (λ = 3.0,))` on a model's problem fell through to CorePotts' identity `remake_parameters`: `prob.p` silently became the one-field NamedTuple and the run failed later ("no field `V₀`"); any non-map value (`3.0`, `(3.0,)`, `[1.0, 2.0]`, `Any[:λ => 3.0]`) was taken as the parameter object the same way. A NamedTuple `u0` to `remake`/`reinit!` threw where symbol pairs work.
- **Rule.** On a model's problem, a NamedTuple `p` is a parameter map equal to the pairs of its fields: one change under D-112 (named values set, computed parameters re-derived iff an input is named, the scalar type kept, tables checked, an unknown field an `ArgumentError` naming it); one naming every parameter sets every value, `(;)` changes nothing. A vector or tuple of `Pair`s is a map too; a `PottsParameters` is a whole object; any other value is an `ArgumentError`, never a silent replacement. A NamedTuple `u0` (to `remake` or `reinit!`) is an operating point equal to its pairs. This holds wherever `remake` runs (ensemble `prob_func` included). A hand-written CorePotts problem (no model) keeps CorePotts' contract: `remake(prob; p = x)` replaces the parameter object with `x`.
- **Frozen acceptance** `p6_0an_remake_namedtuple.jl` (freeze 21e9525a): hand-computed energies on the P6.0ak fixture for NamedTuple ≡ pairs ≡ Dict, chains, whole tables, all-names and empty NamedTuples, Float32, NamedTuple `u0` in `remake` and `reinit!`, setters after a NamedTuple remake, an ensemble `prob_func`; negative controls (unknown name, variable name, mis-sized and asymmetric tables, non-maps, source problem unchanged); the hand-written CorePotts contract as a regression guard. On a1c3ed57, 41 of 54 recorded results fail or error, each from the fall-through; 114/114 against stubs.
- **Review and merge.** Two rounds. Round 1: maps, empty maps, symbolic keys, `remake(prob)` keeping `p`, checkpoints, rejections all correct; should-fix: a whole `PottsParameters` was accepted unchecked (another model's object failed later; a Float32 object turned a Float64 problem into Float32). Round 2: a same-type object is returned as given (the checkpoint fast path); otherwise its names must match (an `ArgumentError` names the differences) and its values are converted through the NamedTuple path. As in SciML, `p = missing`/`nothing` keeps the parameters and `u0 = missing`/`nothing` keeps the state (`reinit!` resets to the problem's state); any other `u0` that is not a state, pairs, a `Dict` or a NamedTuple is an `ArgumentError`.

## D-116 P6.0ap: parameter-setter loose ends (2026-10-03, P6.0ap; coordinator, from the D-112 review)

Amended by D-312: the `setsym` list rule holds for base parameters only; computed parameters are read-only.

- **Context.** `setp(integ, [:λ, :w])` (a parameter and a state) set λ and then threw a `MethodError`; `SII.setsym(integ, [names…])` applied the names one at a time (order-dependent); `SII.remake_buffer(prob, prob.p, keys, vals)` overflowed the stack (SII's untyped fallback and its deprecated `Dict` method call each other); `setp`/`getp`/`integ.ps[x]` on a hand-written CorePotts problem threw `MethodError: symbolic_container(::Nothing)`.
- **Rule.** A `setp` list naming a state is an `ArgumentError` when the setter is built, pointing to `setu`/`setsym`; nothing is set. `SII.setsym(integ, list)` sets the list's parameters as one change (D-112, as `setp`) and its states as `setu` does; a single name is unchanged, an unknown name is an `ArgumentError`, and a rejected parameter value leaves the parameters unchanged. On a model's problem, `SII.remake_buffer(prob, prob.p, keys, vals)` returns a new parameter object equal to `remake(prob; p = Dict(keys .=> vals)).p` (same type, original untouched; an unknown key or a variable is an `ArgumentError`). On a hand-written CorePotts problem whose parameter object is a NamedTuple, its fields are its parameters by name: `getp`, `setp` (one name or a list) and `integ.ps[x]` work on an integrator (values converted to the field's type), `getp` works on the problem, `setp` applied to the problem is the "immutable, use `remake`" `ArgumentError`, a missing field is an `ArgumentError`; a parameter object that is not a NamedTuple has no names (`ArgumentError`).
- **Frozen acceptance** `p6_0ap_setter_loose_ends.jl` (freeze 0a38091e): hand-computed values and energies on the P6.0an fixture plus a cell variable; mixed `setp` on integrator, problem, function and model; `setsym` (parameters, states, mixed, tuple and symbolic lists, all-or-nothing); `remake_buffer` ≡ `remake` with a Dict; hand-written `getp`/`setp`/`ps` with the run using the new value; negative controls. The stack overflow is detected with a `which` check, never triggered in-process. On e006198b, 44 of 67 fail; 82/82 against stubs.
- **Review and merge.** One round, approved (every `setu`/`setsym` use checked: none with lists outside the new tests; states-only, symbolic-array, single-element and device cases unchanged; no ambiguities with SII/MTK/SciMLBase; `setp_oop`/`setsym_oop` now work on a model's problem). Follow-ups before merge: `remake_buffer` on a hand-written NamedTuple parameter object (reached by `setp_oop` now that such problems have names) no longer overflows; a read-only built-in in a list setter is reported as read-only. A mixed `setsym` is all-or-nothing for its parameters only (they are set first).

## D-117 P6.0ao: computed defaults that call functions or read kind tables (2026-10-03, P6.0ao; coordinator, from the D-112 review)

Amended by D-312: the evaluation rules are unchanged; a computed value can no longer be set explicitly.

- **Context.** A computed default was accepted only if substituting the parameter values folded it to a number, so `w = sqrt(a₀) + π`, `exp`/`log`/`abs`/`min`/`max`/`floor`/`mod`/`rem`, `ifelse` and `c ? a : b`, a function registered with `@register_symbolic`, a kind-table read (`V₀[2]`, `J[P, Q]`) and kind tables whose entries call functions failed with "does not reduce to numbers"; `div`/`÷` threw a `MethodError` on `Num` at model build; a table entry reading another table (`R[kind] = [0, V₀[1] − 1]`) lost its index (table literals were not rewritten).
- **Rule.** A computed default (scalar or kind-table entry) is evaluated numerically: parameter values substituted, then evaluated with Julia's functions (Base math, `div`/`÷`, comparisons, `ifelse`, `π`/`ℯ`, registered functions) and kind-table reads. A kind-table read takes kind numbers as everywhere in a model (medium = 0, then `@kinds` order; a kind's name is its number): with `@kinds medium P Q`, `V₀[2] ≡ V₀[Q]`. Values are converted to the problem's scalar type. Re-derivation (D-112) sees through calls and reads.
- **Errors.** A default that cannot be a number is an `ArgumentError` naming the parameter: it reads a variable or built-in (`volume`, `kind`), draws (`rand()`; a default must be deterministic), or reads a kind outside the table. A function failing on the values raises at build or on `remake`, never a silent NaN.
- **Frozen acceptance** `p6_0ao_computed_defaults.jl` (freeze e82dc3f6): hand-computed values and energies on the P6.0ak fixture for Base functions, constants, `ifelse`/ternary/`&&`, `floor`/`mod`/`rem`, `div`/`÷`, a registered function, `V₀[2]`, `V₀[P]`, `J[P, Q] + J[0, 1]`, a table with `sqrt` entries, a table reading a table, chains, D-112 re-derivation and explicit-value survival (remake, operating point, setters), Float32 (to 4 eps); negative controls (`volume`, `kind`, `rand()`, out-of-range kind, a domain error, unknown or asymmetric values). On e006198b, 3 of 4 sub-testsets error for the stated reasons; 105/105 against stubs.
- **Review and merge.** Two rounds. Round 1: the evaluator correct on CPU (chains, lazy `ifelse`, nested table reads, D-112 re-derivation through `_div` and `at`, Float32, NaN, Int parameters; build and `remake` without computed defaults unchanged); blocker: `÷`/`div` on Float32 went through Base's Float64 `div` and did not compile on Metal; should-fix: `÷` in a field rate lost the automatic substep bound. Round 2: `_intdiv` has a Float64-free float method (`round((a - rem(a, b)) / b)`; matches Base while the Float32 quotient is exact, below 2^24, and the sign of a zero result may differ), integer and mixed methods, a zero derivative, and counts as a host op in substep bounds; a model may not define its own `div`/`÷`; a Metal test checks `÷` on parameters, variables, literals and the Int32 volume. A failing call on literal numbers only raises at model build.

## D-118 P6.0p: the fingerprint includes the tick cadence (2026-10-03, P6.0p; coordinator, from the P6.0k2 test author; amends D-016)

- **Gap.** The fingerprint hashed the generated code plus the lattice, spacing, neighbourhood, `T` and solver, so cadences kept outside the generated code were not hashed: the MTK clocks of discrete components (`_Gated` every/offset; `Clock(2)` fingerprinted the same as `ShiftIndex(t, 0)`, and `Clock(1)` at `mcs_duration` 0.5 the same as at 1.0); `@divide … Every(n)` when every rule shares one cadence (`Lifecycle.every`; no gate is generated); `@link`/`@unlink … Every(n)` (`HostPhase.every`). Update cadences already carry their gate in the code. The scope is wider than the row's clocks: the test author found the same gap for `@divide` and `@link`.
- **Rule.** The fingerprint also hashes the resolved cadence of every gated phase, the lifecycle pass and the host phases (every/offset in MCS after `mcs_duration`, or the clock spec). A model whose cadences are all the default (every = 1, offset = 0) keeps its fingerprint, so every published PottsModels system and every model without clocked components is unchanged. A checkpoint does not load into a problem with another schedule (`ArgumentError`, the existing fingerprint check).
- **Frozen acceptance** `p6_0p_cadence_fingerprint.jl` (freeze 3da6f97a): clock periods and phases at cell and model scope, the P6.0k network, `mcs_duration`, `@divide`/`@link` cadences; checkpoints refused across schedules (in memory and on disk) and accepted with the same schedule; controls against clock-time and division-count oracles; 11 fingerprints pinned on 4e81e1eb. On 4e81e1eb 36 of 80 fail (all targets); 80/80 against a stub.
- **Review and merge.** Two rounds. Round 1: the walk reaches every gated phase, host phase and the lifecycle pass; a period-1 clock with a phase is rejected when the clock is built, so it cannot be mis-gated; hashes are stable across sessions and computed once per problem; should-fix: the `Adaptive` ODE solver keeps `dt = mcs_duration` as solver data, so `mcs_duration` 1.0 and 0.5 fingerprinted alike and a checkpoint crossed them. Round 2: a non-default `mcs_duration` is hashed too (pins unchanged). The acceptance law's offset (`Metropolis`/`Barker`) is not fingerprinted either: P6.0aq.

## D-119 P6.0q: a fold reading `time` in a cell ODE runs on Metal (2026-10-03, P6.0q; coordinator, from the P6.0n test author)

- **Finding.** A population fold whose body reads `time` is not hoisted (`time` is not in the model environment); the cell-ODE kernel computes it per cell from the cells' start-of-step ODE state (Jacobi, D-086). A fold reading only `mcs` is hoisted to a model slot; in a rate with both kinds, only the `mcs` one is. Within MCS n's ODE step, `mcs` = n−1 and `time` is the stage or substep time. The `InvalidIRError` (`jl_new_opaque_closure_jlcall`) reported in the row came from the per-cell `rhs` closure that D-103/D-104 removed: on 4e81e1eb the P6.0n fold fixture and the time, mcs, both and two-fold variants under `ExplicitEuler()`, `ExplicitEuler(substeps = 4)` and `RK4()` run on Metal bitwise equal to the CPU Float32 run. No source change.
- **Frozen acceptance** `p6_0q_time_fold_metal.jl` (freeze f39569c8): a regression guard (CPU against a Float64 Jacobi oracle in Float64 and Float32 under Sequential and Checkerboard, negative controls; Metal against CPU Float32 within 4 ulp), wired into `test/gpu.jl` as `P60qOnMetal`.

## D-120 P6.0t: integral refreshes only for readers after the sweep (2026-10-04, P6.0t; coordinator, from the P6.0m3 review)

- **Rule.** The start-of-after-MCS integral refresh covers only integrals read after the sweep (after-MCS updates, equations, lifecycle, discrete and link rules) that the after block does not dirty; integrals read only by the before block or the temperature are fresh from the previous boundary (`end_mcs`/`at_init`). An integral read only by `@observed` has no cell column and no refresh in any phase; observed queries (`sol[:x]`, `observe`) compute it from the saved state (with fold slots where it has hoisted folds), in the problem's scalar type. Values seen by every reader are unchanged. Fingerprints change only for models with such integrals; the PottsModels systems and integral models without such readers keep theirs.
- **Measured** on 432a0a74: 8 observed-only integrals on 128×128 cost 3.6× per warm MCS (2.17 vs 0.61 ms).
- **Frozen acceptance** `p6_0t_integral_refresh.jl` (freeze f020226e): phase tuples of the `PWaste` probe and a mixed-reader fixture (exact refreshed columns and layout), the observed-only model's phases equal to the model without `@observed`, values of every reader against oracles from saved states on Sequential and Checkerboard (before-block, after-block, temperature twin, observed via `sol[:x]`/`observe`), zero warm allocations, per-MCS cost with 8 observed-only integrals ≤ 1.1× without, 8 fingerprints pinned. On 432a0a74, 19 of 109 fail (all on the waste); a prototype passes 109/109.
- **Review (P6.0t, approved, round 2).** Round 1 found (a) an integral read only inside a population fold of a cell-scope discrete component lost its refresh after the sweep — the readers were collected from the compiled ticks, whose folds are slots — so that component ran one MCS behind; readers are now collected from the uncompiled statements; and (b) moving `@observed` to the end reordered the stored integrals (and the fingerprint) of models without observed-only integrals; the old gather order is kept and observed-only operands are appended. Both have non-frozen regression tests that fail on the round-1 commit. Stored integrals keep their order, layout and fold-slot names; observed-only fold slots come last and stay zero in saved states (scratch for observed queries). Measured: 8 observed-only integrals cost 0.97–1.06× per warm MCS (was 3.6×). At merge, the five PottsModels pins in this file that D-122 moved (GranerGlazier, WortelAct, WortelAct connected, MerksVasculogenesis, OpenVTGrowingMonolayer) were re-pinned to the D-122 values (pin lines only; sha256 updated).

## D-121 P6.0aq: the fingerprint includes the acceptance law (2026-10-03, P6.0aq; coordinator, from the P6.0p review; amends D-016, after D-118)

- **Gap.** The `@sweep` acceptance law (`Metropolis`/`Barker`) and its `offset` are solver data in `CPMFunction.acceptance`, outside the generated code, so every law/offset combination fingerprinted alike and a checkpoint loaded across them. Temperature and `combine` are lowered into the generated temperature function (already hashed); `mcs_duration` is hashed since D-118; the T ≤ 0 tie rule is fixed, not a parameter.
- **Rule.** The fingerprint also hashes a non-default acceptance law (anything other than Metropolis) and a non-zero offset; the default (Metropolis, offset 0, given or omitted) keeps its fingerprint, so every PottsModels system is unchanged. A checkpoint does not load into a problem with another law or offset (`ArgumentError`).
- **Not in the fingerprint.** The algorithm (`SequentialCPM`/`CheckerboardCPM`) and its `acceptance`/`proposal` keywords are run choices made at `init`, like the backend: a checkpoint may continue under another algorithm, a statistical not exact continuation (D-063).
- **Frozen acceptance** `p6_0aq_acceptance_fingerprint.jl` (freeze 763e2a2d): six law/offset variants pairwise distinct in Float64 and Float32; checkpoints refused across them in memory and on disk and accepted with the same law; controls on accepted-copy counts, temperature/`combine` hashing and cross-algorithm continuation; default fingerprints pinned. On 432a0a74, 44 of 116 fail (all targets); 116/116 against a stub.
- **Follow-up.** `@relations proposal`/`contact` are not fingerprinted either (P6.0ar).
- **Review (P6.0aq, approved, round 1).** All five `SweepSpec` fields are now covered (temperature and combine through the generated code, `mcs_duration` by D-118, law and offset here); `CPMFunction` has one construction site, so `remake` is covered; `-0.0` equals the default; NaN gets its own stable fingerprint. Nits recorded as P6.0as: a NaN offset is accepted by `sweep_spec`, and a user closure as `combine` hashes by its compiler-generated name, which may differ across sessions. A Float32 offset below Float32 precision fingerprints apart from the default although it runs identically — safe (refuses a loadable checkpoint), kept.

## D-122 P6.0ar: the fingerprint includes the proposal and contact neighbourhoods (2026-10-04, P6.0ar; coordinator, from the P6.0aq test author; amends D-016, after D-121; re-pins D-104/D-107/D-108/D-118/D-121 fixtures)

- **Gap.** `@relations proposal` and `@relations contact` were not hashed: proposal omitted, `Moore(1)` and `VonNeumann(1)`, and contact `VonNeumann(1)`/`Moore(1)`/`Moore(2)`, all fingerprinted alike, so a checkpoint loaded across copy neighbourhoods and across contact neighbourhoods although the contact one changes the energy.
- **Rule.** The fingerprint also hashes the proposal and contact neighbourhoods, each resolved on the problem's lattice (`CorePotts.relation(spec, lattice)`: canonically ordered offsets and weights) and hashed with its role, only when the resolved relation differs from its default — `VonNeumann(1)` for the proposal, the lattice's `neighborhood` for the contact. A spec that resolves to the default fingerprints like omission (`VonNeumann(1)`, `NeighborOrder(1)`, a permuted `Stencil`, `Moore(1)`/`Hex(1)` on a hexagonal lattice); weights hash by value, so a weight closure is session-stable. A checkpoint does not load into a problem with another proposal or contact neighbourhood (`ArgumentError`).
- **Model vs run.** `@relations proposal` is part of the model and fingerprinted; the algorithm's `proposal` keyword (`SequentialCPM(; proposal)`) stays a run choice under which a checkpoint may continue (D-121).
- **Re-pinned.** The default proposal is `VonNeumann(1)`, not the lattice neighbourhood, so no rule keeps both the models declaring `proposal = Moore(1)` and the fixtures omitting it on their old pins. The fewest pins move by hashing only non-defaults: GranerGlazier, WortelAct, WortelAct connected, MerksVasculogenesis, OpenVTGrowingMonolayer and the `P60AF_FP_COUNTER` fixture get new pins in the earlier frozen files (`p6_0p`, `p6_0aq`, `p6_0x`, `p6_0ag`, `p6_0ah`, `p6_0af`), whose sha256 entries are updated under this decision. Only fingerprint pins change; no dynamics. AkeebInvasion, SingleDivisionFixture and every fixture without `@relations` keep theirs.
- **Frozen acceptance** `p6_0ar_neighbourhood_fingerprint.jl` (freeze 2dd345e2): pairwise-distinct fingerprints across proposal and contact neighbourhoods (square 2D Float64/Float32, a VonNeumann-neighbourhood lattice, hex, 3D), explicit default equal to omission, checkpoints refused in memory and on disk and loaded across explicit default/omission, energy and acceptance controls, a lattice-geometry negative control, unchanged pins, and the five moved systems differ from their old pins. On f137f929, 113 of 291 fail (all targets); a prototype passes 291/291.
- **Follow-up.** Named relations (`@relations far = Ball(2.0)`) and inline gather relations (`Moore(1)(42)`) collide the same way (P6.0at).
- **Review (P6.0ar, approved, round 2).** Round 1 found that resolving the default relations threw on a thin periodic lattice (width 1 or 2) where a model declares a non-aliasing `Stencil` and used to build; the default is now resolved leniently (an unresolvable default differs from any declared relation), with a non-frozen regression test. Accepted, safe direction: relations compare bitwise, so a `-0.0` weight or a constant `Weighted` equal in energy to the unweighted spec fingerprints apart and refuses a checkpoint that could have loaded.

## D-123 P6.0as: `@sweep` validation and `combine` identity (2026-10-04, P6.0as; coordinator, from the P6.0aq review; amends D-016/D-121)

- **Gap.** `sweep_spec` accepted a non-finite `offset`: NaN makes every acceptance comparison false, ±Inf accepts or rejects every copy. The cell-scope temperature interpolates the `combine` object into the generated code and the fingerprint hashes its printed form. A named function prints its module path and name and a callable struct its type and fields — both stable across sessions — but an anonymous function or closure prints as a compiler-generated, session-counter name (`var"#2#3"()` vs `var"#23#24"()`) and its body is never hashed: the same model is refused across sessions, and two different anonymous functions can collide across sessions, letting a checkpoint load across them.
- **Rule.** `offset` must be finite: NaN, Inf and -Inf are an `ArgumentError` from `@sweep` (`sweep_spec`), for Metropolis and Barker, Float64 and Float32. `combine` must have a stable identity: a named function (a constant global binding, identified by module path and name) or an instance of a named callable type (identified by its printed type and fields). Concretely, `combine` is rejected (an `ArgumentError` from `@sweep` naming `combine`, whatever the temperature's scope) when its printed form — exactly what the fingerprint hashes — contains a compiler-generated name (`var"#`): an anonymous function, a closure, a local named function, a function in a gensym'd module, or a wrapper holding one (`Base.Fix2(anon, 1)`, a struct with an anonymous-function field, `min ∘ anon`); stable wrappers such as `min ∘ max`, `splat(min)` and `Base.Fix2(min, 1)` are accepted. `offset` must be a `Real` that is finite after conversion to Float64; to carry parameters, define `f(a, b) = …` or a callable struct. Generated code for named `combine` is unchanged, so every fingerprint and pin stays. A named function's body is not hashed: redefining it under the same name is the user's contract, as for any user function. Docs that showed an anonymous `combine` (the CC3D `ArithmeticAverage` translation) use a named function.
- **Frozen acceptance** `p6_0as_sweep_validation.jl` (freeze dd644a5f): non-finite offsets rejected and finite ones accepted (0, -0.0, 2, -1.5, 2.0f0, 1e300); the four unstable `combine` forms rejected at cell, copy and Barker scope; named and callable-struct `combine` fingerprint alike in a perturbed subprocess whose checkpoints load here, another struct's refused; no `var"#` in the temperature code; negative controls; unchanged pins. On b14a81cd 38 of 160 fail (all targets); a prototype passes 182/182.
- **Follow-up.** `mcs_duration` is not validated either (NaN or ≤ 0) (P6.0av).
- **Review (P6.0as, approved, round 2).** Round 1 found the first check (type name and global binding) wrong both ways — it accepted `Base.Fix2(anon, 1)`, a struct holding an anonymous function and gensym'd-module functions, and rejected `min ∘ max`, `splat(min)` and singleton `<: Function` structs; the check now tests the printed form, with a non-frozen regression test that fails on the round-1 commit. Non-Real offsets give the same `ArgumentError`; a finite `BigFloat` that overflows Float64 is rejected (coordinator, round-2 nit). A Pluto workspace function is accepted but tied to its notebook session (documented).

## D-124 P6.0at: the fingerprint includes named and inline gather relations (2026-10-04, P6.0at; coordinator, from the P6.0ar test author; amends D-016, after D-122; re-pins D-121/D-122 fixtures)

- **Gap.** A named relation (`@relations far = Ball(2.0)`, read by `contacts(far)` or a fold `for n in far(site)`) and an inline gather relation (`Moore(1)(42)`, numbered `gather1`, `gather2`, … by the compiler, D-107) reach the generated code only as fields of the run context (`ctx.far`, `ctx.gatherN`). Their resolved offsets and weights are runtime data, so the code hash sees the name and which statement reads which gather, but not the relation itself. Measured on e4b6ab51, these fingerprinted alike and let a checkpoint load across them although the energy or the dynamics differ: `contacts(far)` with Ball(2.0)/Ball(3.0)/Moore(2)/Weighted 2 vs 3; a named fold in an energy, cell ODE or drive; an inline `Moore(1)(40)` vs `Moore(2)(40)` in an energy, cell ODE, drive or site update.
- **Rule.** The fingerprint also hashes every named or inline gather relation that the generated code reads (a `ctx.<name>` read in a recorded function other than `lattice`, `contact` and `surface`). Each is resolved on the problem's lattice (`CorePotts.relation(spec, lattice)`: canonically ordered offsets, weights by value) and keyed by its context name, in sorted order. There is no default to skip. Specs that resolve alike fingerprint alike: `Ball(1.5)`, `Moore(1)` and a permuted Stencil on a square lattice; `Hex(1)` and `Moore(1)` on a hexagonal lattice; `NeighborOrder(3)` and `Moore(1)` in 3D; `NeighborOrder(2)` and `Moore(1)` inline; a permuted inline Stencil. A checkpoint does not load into a problem with another such relation (`ArgumentError`). Proposal and contact keep their D-122 rule.
- **Already in the code, not hashed again.** The relation's name (renaming `far` changes the fingerprint, as renaming anything the code reads does) and the use site of each inline gather.
- **Not in the fingerprint.** A relation that nothing reads; a relation read only by `@observed` quantities (observed functions are built at query time and are not fingerprinted; they change no dynamics and no saved state); `surface` (not declarable, always the lattice neighbourhood).
- **Re-pinned.** A gather has no default, so every system that reads one moves: WortelAct (both variants; its drive folds an inline `Moore(1; include_self = true)`) and the P6.0ah fixture `P60ahAt` (an inline `Moore(1)(42)`). Their pins in `p6_0aq`, `p6_0p`, `p6_0t`, `p6_0x` and `p6_0ah` (9 lines) are re-pinned under this decision by the implementer (pin lines only; sha256 updated), as are the same systems' pins in any frozen file merged meanwhile (e.g. `p6_0av`), at merge. Only fingerprint pins change; no dynamics. GranerGlazier, MerksVasculogenesis, OpenVTGrowingMonolayer, SingleDivisionFixture, AkeebInvasion, XPlain/XPair (the ROADMAP's example was wrong: they read no gather) and every relation-free fixture keep theirs.
- **Frozen acceptance** `p6_0at_relation_fingerprint.jl` (freeze a5a2ed6f): twins pairwise distinct per usage (contacts, named fold in an energy, cell ODE, drive, inline gather in an energy, cell ODE, drive and site update; square 2D Float64/Float32, hex, 3D); alike-resolving specs equal; unused and observed-only relations not hashed; checkpoints refused in memory and on disk, and loaded across alike or unread relations; energy, ODE and site-update controls; renaming and use-site controls; unchanged pins; the moved systems differ from their old pins. On e4b6ab51, 82 of 274 fail (all targets); a prototype passes 274/274.

- **Review (P6.0at, approved, round 2).** Round 1 approved: every relation read in codegen is a literal `ctx.$rel` (folds, contacts), so the walk misses none; every use site (division and link `when`, model ODE, temperature, constraint, field PDE, Adaptive cell ODE) moves the fingerprint; printing is session-stable (Int32 offsets, Float32 weights); no double hashing with D-122; about 6 µs per build. Its nit (a relation named `spacing` or `lattice` hit a `FieldError` in the new loop) is fixed in round 2: those names, with `mobility`, are refused in `mtkcompile` with CorePotts' reserved-names error. At merge the coordinator re-pinned WortelAct (both variants) in `p6_0as` and `p6_0au`, merged meanwhile. Follow-up P6.0ax (an inline gather in a division `when`, pre-existing).

## D-125 P6.0au: `integral` is not available in drives and constraints (2026-10-04, P6.0au; coordinator, from the P6.0t review)

- **Gap.** `_check_geometry` rejected `integral` only in energies, and `_integrals_folds` never gathered it from `@drive` or `@constraint`, so it had no cell column. A plain `integral(u)` failed during lowering with the generic "is per cell" message; inside a population fold over cells (`sum(integral(u) for c in cells if c == new)`, also in `Chemotaxis` arguments) the model and problem built and the first `solve` failed with `FieldError: … no field integral_…`.
- **Rule.** Drives and expression constraints are evaluated per copy attempt inside the sweep (`_delta_H_expr`; the constraint test), where σ changes at every accepted copy, while an integral is refreshed only between sweeps. As in energies, any `integral(…)` in a `@drive` (including `Chemotaxis` arguments) or an expression `@constraint` is an `ArgumentError` at build (`mtkcompile`) naming `integral`, the statement, and the workaround: keep it in a cell variable updated `@before_mcs` (`s ~ integral(x)`) and read `s[new]`, `s[old]`. `connectivity` and `no_extinction` carry no user expression. Integrals in updates, equations, the lifecycle, link rules, discrete ticks, the temperature and `@observed` are unchanged; no fingerprint changes.
- **Frozen acceptance** `p6_0au_integral_readers.jl` (freeze f100885b): rejections for 4 drive forms (plain, cell fold, a block next to an accepted drive, `Chemotaxis` strength), 3 constraint forms (plain, cell fold, next to `connectivity`/`no_extinction`) and `integral(Pre(u))` in a drive; the `@before_mcs` workaround as a constraint and as a drive against an oracle from saved states on Sequential and Checkerboard (the vetoed cell never gains a site, a control without the veto grows); integrals elsewhere still work; energies still reject; integral-free cell folds in drives and constraints as a negative control; 11 fingerprints pinned. On e4b6ab51, 41 of 113 fail (all on the gap); a prototype passes 113/113.
- **Follow-up.** `@on_copy` right-hand sides reading an integral run during the sweep and read the value from the last boundary (P6.0aw).
- **Review (P6.0au, approved, round 1).** No bypass found: `Chemotaxis` (`when=` and field argument), `ifelse`, `@extend` bases and extensions, functional `extend`, 3D; no false rejection (a variable named `integral_u`, integrals in ODEs and `@after_mcs`, model-scope folds). The documented workaround runs as written on Sequential and Checkerboard. A copy-scope temperature may read `integral` directly (start-of-MCS value, kept on purpose); the drive page says so (coordinator, merge).

## D-126 P6.0av: `@sweep mcs_duration` validation (2026-10-04, P6.0av; coordinator, from the P6.0as test author; amends D-118/D-123)

- **Gap.** `sweep_spec` stored `Float64(mcs_duration)` unchecked, and every reader trusts it: the `Adaptive` interval `[mcs, mcs + 1) × mcs_duration`, the `ExplicitEuler`/`RK4` step, the field step's substep count, the clock cadence `dt / mcs_duration`, and the fingerprint. Measured on ab26cd37 for `D(y) ~ -y`: NaN or ±Inf builds; `Adaptive` then throws `NaNTspanError` at the first solve, Euler and RK4 return Success with y = NaN, the auto-substep field step throws `InexactError`. 0 freezes time (Success, y = 1); −1 runs time backwards silently (`Adaptive` y = e³). A non-Real value (`:a`, `1 + 1im`, `"1"`, a symbolic parameter) throws a `MethodError` or `InexactError` naming neither `@sweep` nor `mcs_duration`. `big"1e400"` is stored as Inf and `big"1e-400"` as 0.0.
- **Rule.** `mcs_duration` must be a `Real` that is finite and > 0 after conversion to Float64. Anything else is an `ArgumentError` from `@sweep` (`sweep_spec`) naming `mcs_duration`, so building the system throws, not `PottsProblem` and not the first `solve`, for Metropolis and Barker, whether the value is a literal, a constructor keyword or comes through `@extend`. Rejected: NaN, ±Inf (Float64 and Float32), 0, −0.0, negative values, a `BigFloat` that overflows or underflows Float64, non-Real values and a symbolic parameter (the duration is a number of the sweep, not a model parameter). Every positive finite value (Int, Float32, Rational, BigFloat, 1e300, floatmin) is accepted as before and stored as `Float64(mcs_duration)`. Generated code and fingerprints are unchanged, so every pin stays. `PottsProblem`, `remake` and `solve` do not take `mcs_duration`, so `@sweep` is its only public entry point. Coordinator: the `offset` (D-123) and `mcs_duration` checks also live in an inner `SweepSpec` constructor, so a hand-built `SweepSpec` passed to `PottsSystem(; sweep)` cannot bypass them (the messages stay those of `@sweep`).
- **Frozen acceptance** `p6_0av_mcs_duration.jl` (freeze 6372ed38): invalid durations rejected at build per law, as literals, structural keywords, in field and clock models, as a symbolic parameter and through `@extend` (own `@sweep` and inherited base keyword); the same values rejected by `Potts.sweep_spec`; accepted values stored exactly; hand-checked runs at md = 0.5 (Euler 0.125, RK4, `Adaptive` e^−1.5, md = 2 e^−6, field 144·0.975³, clock ticks [0, 0, 1, 1, 2]); `PottsProblem`, `remake` and `solve` refuse the keyword; negative controls; unchanged pins (14 fixtures and every PottsModels system). On ab26cd37 95 of 176 fail (all in the rejection section); a prototype passes 231/231.
- **Review (P6.0av, approved, round 1).** The round-2 implementation also moved the D-123 `combine` check into the `SweepSpec` constructor (coordinator), so a hand-built spec cannot skip any of the three checks; `methods(SweepSpec)` is the inner constructor alone; serialization round-trips; fields stay Float64, pins unchanged. Coordinator nits at merge: the rejected value's type is in the message (a `Num` wrapping 0.5 printed as "got 0.5"), docstring order. At merge, WortelAct's pins in `p6_0av` re-pinned under D-124.

## D-127 P6.0b2: re-declared edge variables keep their relationship; operating-point edge values seed initial links (2026-10-04, P6.0b2; coordinator, from the P6.0b review; amends D-058)

- **Gap.** `_bind_edge_scope` bound an unscoped `x(edge)` to its body's only relationship before `@extend` merged, and `extend` keeps the extension's variable of each name. An extension that re-declared a base edge variable to change its default (`@variables rest(edge) = 9.0`, the D-114 idiom) while adding one relationship of its own (`tether`) moved `rest` to `tether`; `mtkcompile` then failed on the base's own term ("edges(bond) reads `rest`, an edge variable of relationship `tether`"); with no own relationship over a two-relationship base, or with two own, it was "ambiguous"; an explicit `rest(tether)` moved the payload silently when no base term read it. Separately, `_initial_state` skipped edge variables, so `:rest => 9.0` (or `[1.0, 2.0]`) in the operating point was accepted and ignored.
- **Rule.** (1) An unscoped `x(edge)` in an extension body that re-declares an inherited edge variable keeps the inherited relationship, whatever relationships the body declares; only its default (D-114) is the extension's. A new unscoped edge variable keeps D-058 (the body's only relationship; "ambiguous" with several). An explicitly scoped re-declaration naming another relationship is an `ArgumentError` when the extension is built (`@extend`/`extend`), naming the variable and both relationships: a payload column belongs to one relationship (as a name keeps its category, D-113). (2) An edge variable's operating-point value is its initial value on every initial link of its relationship (both ends, converted to `T`), at construction and in `remake(prob; u0 = op)`. It must be a number; anything else is an `ArgumentError` naming the variable (per-link values are not guessed). Links created by `@link` start at the declared default (compiled into the rule). The operating point is state and never changes the fingerprint; generated code and every pin are unchanged; no runtime path changes, so no gate run.
- **Frozen acceptance** `p6_0b2_link_followups.jl` (freeze 55c75d6b): re-declarations with one, two or no own relationships (and `@extend rest = …`) matched against explicitly scoped oracles by edge-variable sets, initial payloads, hand-computed total energies (3264 + 72 + 6, …) and fingerprints; the extension's own term reading the re-declared variable; explicit re-scope rejected at build (read and unread bases); D-058 controls; operating-point values (Int, Float32, per relationship, no initial links, `remake`, kept through a run, `selfcheck`); `@link`-made links at the default; non-numbers rejected; fingerprints pinned. On 18861b25, 25 fail and 2 error of 56 (all targets); a prototype passes 77/77 and the Potts and PottsModels suites.
- **Review (P6.0b2, approved, round 2).** Round 1 found that functional `extend` disagreed with `@extend` for a body built on its own (its unscoped `rest(edge)` was already bound to the body's only relationship, then rejected as a re-scope). An implicit D-058 binding is now marked internally (`implicit_relationship`, not DSL, not hashed: marked and unmarked bodies fingerprint alike) and re-bound to the base's relationship by `extend`; the mark is dropped after each merge, so only the extension's own variables are re-bound. Also: two `@extend` bases declaring one edge variable on different relationships is a clear "rename one" error; re-declaring an inherited edge variable as a cell variable (or the reverse) is an `ArgumentError` at build, not a `KeyError` at `mtkcompile`; an operating-point edge value may be a parameter expression, evaluated at construction (a later `remake` of parameters does not re-seed it). A chained functional `extend(extend(x, a), b)` with conflicting bases still gets the re-declaration wording (nit).

## D-128 P6.0v2b: a custom frozen rule declares the leaves it reads (2026-10-04, P6.0v2b; coordinator, from the P6.0v2 review; audit R4; refines D-081/D-092)

- **Gap.** A custom-rule `refresh_frozen!` (`remake_frozen` without `frozen_kinds`) snapshots the whole state to the host on a device: σ, every cell column, every model, site and history leaf, so per-refresh bytes grow with quantities the rule never reads. A custom rule is host code and cannot be scanned for its reads.
- **Rule.** `CorePotts.frozen_reads(sys)` (public, not exported, beside `frozen_varies`/`frozen_kinds`; default `nothing`) is a tuple of Symbols, each `:σ` or a cell column name, as in `HostPhase(...; reads)` (D-092). With a declaration, a device refresh copies only those leaves to the host, then the mask up; what the rule sees in undeclared leaves is unspecified. `nothing` keeps the whole-state snapshot. A name that is neither `:σ` nor a cell column is an `ArgumentError` by the first refresh, on every backend. The standard rule ignores the hook and still runs on the device. Model and site leaves cannot be declared; a rule that reads them uses the fallback. No gate model uses a custom rule, so warm steps are unchanged.
- **Frozen acceptance** `p6_0v2b_frozen_refresh_bytes.jl` (freeze ed72ba35): on Metal, per-refresh (syncs, transfers, bytes) of a declared custom rule steady and identical between twins differing only in unused cell, model and site quantities, bytes ≤ σ + read columns + nsites (mask up) + 16 B; the standard rule twin-invariant and ≤ 16 B for a direct call; the undeclared fallback's twins differ (negative control); masks hand-checked (16, then 32 frozen sites) and equal to today's on the CPU. On 18861b25, 3 of 70 CPU and 6 of 90 Metal tests fail (all the gap); a prototype passes 74 CPU and 94/94 Metal.
- **Review (P6.0v2b, approved, round 2).** Round 1 found that a repeated name (`(:σ, :stiff, :stiff)`) passed `init` and failed on Metal at the first refresh with an `ErrorException` (duplicate `NamedTuple` field); a declaration must now be a tuple of distinct Symbols, checked at `init` and every refresh on every backend. Undeclared leaves are the live device arrays (docstring): reading them on the host errors on scalar indexing, and `Array(...)` works but is an uncounted transfer; making them absent was considered and not done, to keep the `HostPhase` (D-092) precedent. Metal per refresh: declared (1, 3, 1408) for both twins; undeclared (1, 6, 1792) / (1, 11, 3460); standard rule (0, 1, 12).

## D-129 P6.0aw: `integral` is not available in `@on_copy` right-hand sides (2026-10-04, P6.0aw; coordinator, follow-up of D-125)

- **Gap.** `_dry_lower` checked drives and expression constraints with `_check_copy_integral` (D-125) but lowered an `@on_copy` right-hand side without it. A bare `integral(u)` failed with the generic "is per cell" message. Inside a fold over cells (`sum(integral(u) for c in cells if c == new)`, also with `Pre(u)`), site-scope (`x[target] ~ …`) and cell-scope (`y[new]`/`y[old] ~ …`) on-copy updates built and ran on Sequential and Checkerboard, writing the integral as refreshed at the start of the MCS while σ moved at every accepted copy. When an energy read the written cell variable (D-045), that stale value entered ΔH.
- **Rule.** An `@on_copy` right-hand side runs at every accepted copy inside the sweep, while an integral is refreshed only between sweeps. As in drives and constraints, any `integral(…)` in it (bare, in a fold, with `Pre`, at any scope) is an `ArgumentError` at build (`mtkcompile`, hence `PottsProblem`) naming `integral`, the statement (`@on_copy`) and the workaround: keep the integral in a cell variable updated `@before_mcs` (`s ~ integral(x)`) and read `s[new]`, `s[old]` — the same start-of-MCS value, explicitly. The message is D-125's, with "every accepted copy" in place of "every copy attempt". Integrals in updates outside the sweep (`@before_mcs`, `@after_mcs`, including integrals of variables that `@on_copy` writes), equations, the lifecycle, link rules, discrete ticks, `@observed` and the temperature (D-125 review) are unchanged. No fingerprint changes.
- **Frozen acceptance** `p6_0aw_on_copy_integral.jl` (freeze 4bee5b45): 7 rejected forms (3 site-scope, 4 cell-scope including a write an energy reads), each at `mtkcompile` and `PottsProblem`; the `@before_mcs` workaround read by a site and a cell `@on_copy` against a hand oracle on Sequential and Checkerboard, with margins that separate a stale from a fresh read; negative controls (integral-free `@on_copy`, an `@after_mcs` integral of an on-copy-written variable); 5 fingerprints pinned (WortelAct's at its pre-D-124 value: re-pin at merge if P6.0at lands first). On bff31b39, 72 of 396 fail (all the gap); a prototype passes 396/396.
- **Review (P6.0aw, approved, round 2).** Round 1 found that an `integral` in the left-hand-side index (`y[ifelse(…integral…, new, old)] ~ 1.0`) bypassed the check (an internal `FieldError` at `PottsProblem`, or a silent stale read when the integral was also gathered); the check now covers both sides of an on-copy statement. Manual pages (variables table, drive note) name on-copy updates. At merge, WortelAct's pins in `p6_0aw` re-pinned under D-124.

## D-130 P6.0c2: canonical solver strings, session-bound closures and reserved suffixes (2026-10-04, P6.0c2; coordinator, from the P6.0c round-3 review; amends D-016/D-078, after D-123)

- **Gap.** Measured on c0f80561: (a) `_canonical_value` printed a non-scalar value nested deeper than 8 levels, or a cyclic one, by its type alone, so `Adaptive(Rodas5P(); isoutofdomain = Guard(nest(12, 1.0)))` and the same with `2.0` fingerprinted alike; given to two unknowns through `solvers`, they shared one group and the second solver was silently dropped. (b) A closure or anonymous function in an `Adaptive` solver (a keyword such as `isoutofdomain`, or an algorithm field such as `step_limiter!`) printed by its compiler-generated name (`var"#2#3"{…}`) and its body was never hashed: three fresh processes, two with the same script and one with another closure body at the same position, all fingerprinted `0xc32461b1959c28dc`, and a checkpoint loaded across all of them. (c) `_check_internal_suffix` missed vector names (`@variables v__ode(cell)[1:2]`, `@parameters d__tick[1:2]`), `@observed` names and component observed names (`comp₊w__ode`); component unknowns, discrete nodes and component parameters were already rejected.
- **Rule.** (1) A value nested deeper than the canonical printer's cap (8 levels), or a cyclic value, is an error when its canonical string is built, never a truncation; for a solver, `PottsProblem` and `remake` throw an `ArgumentError` naming `Adaptive` and, for a keyword, the keyword. Grouping by `isequal` is rejected: a fingerprint cannot depend on it. (2) A closure or anonymous function in an `Adaptive` solver is accepted (coordinator, AUTONOMY §2 principle 1: idiomatic SciML; unlike D-123's `combine`, which enters generated code and stays rejected). When the canonical solver string contains a compiler-generated name (`var"#`), the fingerprint also hashes a per-session token drawn when Potts loads (`__init__`). Within a session the same closure, or one of the same type and captures, fingerprints alike and its checkpoints load; different closures fingerprint apart. Across sessions the fingerprint always differs, so a checkpoint never loads into another session (the fingerprint `ArgumentError`) and cannot collide with another session's closure. Named functions, callable structs and stable wrappers (`Returns(false)`) fingerprint as before and load across sessions; to resume in a new session, use one of these (documented). The canonical string and solver grouping are unchanged; the token enters only the fingerprint hash. (3) Every declared name is checked for `__ode`, `__tick` and `__next`, including vector names, `@observed` names and component observed names; the `ArgumentError` at build or `mtkcompile` names the quantity and the suffix. A name that contains a suffix elsewhere (`v__oder`, `ode__d`) is accepted. (4) `tools/fingerprint_compare.jl [A] [B]` compares the fingerprints of the published systems and ODE fixtures between two checkouts (B defaults to a `git archive HEAD` copy of A): the merge check of D-078. (5) AUTHORING §6 and INTERNALS §1.6 state the after-MCS order: updates, field steps, cell ODEs, model ODEs, discrete ticks, links; then the lifecycle and the boundary. No closure-free canonical string changes, so every pin stays.
- **Frozen acceptance** `p6_0c2_canonical_followups.jl` (freeze 4a25bad4, re-frozen c7ec6f61 for rule 2): depth-12, depth-30, cyclic and algorithm-field values rejected via `ode_solver`, `solvers` and `remake`; 7 closure forms build via all three; in-session identity, distinctness and checkpoint loads; three fresh subprocesses whose same-source and other-body closures fingerprint apart and refuse each other's checkpoints; stable solvers alike in a perturbed subprocess and load; suffix rejections with regression guards and accepted-name controls; the tool exists and parses; 19 unchanged pins. On c0f80561, 31 of 199 fail (all targets); a prototype passes 200/200.
- **Review (P6.0c2, approved, round 1).** Every compiler-generated form tried prints with `var"#` (anonymous, module and local closures, `@eval` gensyms, nested in `Fix1`/`ComposedFunction`/generators); only `Base.Experimental.@opaque` does not, and it fails loudly at the depth cap. Realistic SciML values (`ContinuousCallback` of named functions, `AutoFiniteDiff`, Krylov linsolves) build and are not session-bound. Published models reach canonical depth 2; a closure-weighted gather capturing a dict of vectors, 5. Token: the child task leaves the caller's own `rand` stream unchanged but shifts the seeds of tasks spawned afterwards (comment corrected); with a seed set before loading, uniqueness rests on `time_ns()` and `getpid()`. Nits applied: deep values outside the solver path (gather-spec ordering, `_symkey`) are an `ArgumentError` naming the part; the compare tool removes its archive copy and warns on a dirty tree (tracked files). Pre-existing, filed and folded into P6.0z (D-134): a closure-weighted lattice neighbourhood is not hashed by value (P6.0az).

## D-131 P6.0ay: the P6.0t cost check is structural, with a loose paired timing backstop (2026-10-04, P6.0ay; coordinator, from the P6.0au merge; re-freezes D-120's `p6_0t_integral_refresh.jl`)

- **Gap.** D-120's frozen cost check (8 observed-only integrals cost per warm MCS `to <= 1.1 * tl`, minimum of 3 interleaved rounds) failed under parallel agent load (1.854 vs 1.545 ms at the P6.0au merge; 1.075 vs 0.975 ms at the P6.0av merge; twice in implementer runs at load average 11–27) and passed alone each time. A failure there also aborted `lib/PottsModels/test/runtests.jl`'s bare `include` chain, so every later frozen file went unrun.
- **Rule.** The cost testset (both algorithms) checks the cost structurally, on the problem `init` runs: the phase types and refreshed integral columns of `prob.f.phases` (before_mcs, after_mcs, end_mcs, at_init) with the 8 observed-only integrals equal those without them, and after_mcs refreshes exactly one column; the `integral_*` cell columns of `prob.u0` are equal, and there is one. Timing stays as a backstop: 15 paired rounds (both models timed back to back, order alternating; 20 warm MCS, best of 3), minimum ratio ≤ 1.5 (the waste is ≈ 3.6×). Only that testset and header item 3 change in the frozen file (sha256 updated, decision D-131); D-120's other checks, fixtures and pins are unchanged. Timing-ratio defect checks in frozen files should be structural where the defect is structural, with any wall-clock bound loose enough to hold under parallel load.
- **Frozen acceptance** re-freeze 4aec8a82 (+ header item 3, coordinator). On d23c9202 (P6.0t's parent) 9 of 12 fail on each algorithm (after-block refreshes 9 columns instead of 1; 9 columns instead of 1; timing minimum ratio 1.99–2.90 under load); on c0f80561 12/12 pass on each algorithm at load averages 12–60 (paired ratios 0.99–1.04).
- **Suite.** PottsModels' test files and acceptance files now run as one testset per file inside an outer testset with Aqua (80ecf09e, not frozen): a failing or load-erroring file is recorded, later files still run, and the run still exits 1. The first `@testset "PottsModels"` block stays top-level.
- **Review (P6.0ay, approved, round 1).** Reproduced 9 of 12 failing on d23c9202; the structural checks run on what `step!` executes (`integ.f.phases`) and fail loudly, not silently, under a harmless rename (anchoring length checks); per-file testsets keep top-level definitions global, count `@test_broken`, and exit 1 on a failure. Nits for a future re-freeze: the structural checks repeat per algorithm; a lifecycle-equality guard would close the one path only the timing backstop sees.

## D-132 P6.0ax: inline gathers outside the copy step are numbered (2026-10-04, P6.0ax; coordinator, from the P6.0at review; amends D-107, after D-124)

- **Gap.** Inline gather relations are named `gather1`, `gather2`, … (D-107) by scanning `all_exprs` in `mtkcompile`, which covers only the copy step and the boundary updates, ODEs, fields, ticks and temperature. Six sites lower gathers but were not scanned, so their spec had no name. Measured on fe057508: `KeyError: key <spec> not found` at build for a division `when`, a division state rule, a `@link`/`@unlink` `when` and an `edges(rel)` energy, and at the first `observe` for an `@observed` quantity. The named fold of the same spec worked at every site; a spec shared with a scanned site already worked (one relation). No site silently read another's relation.
- **Rule.** Every inline gather the compiler lowers is numbered. The scan covers `all_exprs`, then division `when`s, non-`Split` division rules, link rule `when`s, edge energies, `@on_copy` update indices, and observed quantities last. Earlier numbers are unchanged, so every model that built before keeps its fingerprint. An inline gather behaves exactly like the named fold of the same spec. Gathers at the new generated-code sites are fingerprinted under D-124. A gather read only by `@observed` is not fingerprinted, and adding an `@observed` quantity never renumbers the gathers of the generated code. (It can still change the fingerprint, and the trajectory under a fixed seed, when written before other statements: gather bound-variable names, population variables and `rand()` addresses share one build counter, `_next_number!`; pre-existing, folded into P6.0z per D-134. The frozen file's header states the stronger claim; its tests place observed quantities last.) `along` with a non-constant expression stays unsupported, named or inline (not a gather question).
- **Frozen acceptance** `p6_0ax_gather_scan.jl` (freeze 4c11770a): hand-checked values at each site on static fixtures (division MCS, rule values, link and unlink times, edge and observed values), with negative controls; inline equals named under a fixed seed (Sequential and Checkerboard); distinct relations when several sites read different specs; D-124 distinctness at the new sites (Float64 and Float32), alike-resolving specs alike, observed-only gathers not fingerprinted; checkpoints refused across them; 21 unchanged pins. On fe057508, 61 of 140 error (all KeyError at the gap); a prototype passes 242/242.
- **Follow-up.** CheckerboardCPM's preflight refuses a relation that reaches beyond the footprint even when only an MCS-boundary rule reads it (e.g. a named `Ball(2.0)` in a division `when`; pre-existing, named and inline alike): P6.0ba.
- **Review (P6.0ax).** Round 1 changes requested: an inline gather in an `@on_copy` update index was not numbered (`KeyError` at build) and its read reach was missing from the footprint; this decision overstated `@observed` fingerprint stability (the shared build counter, folded into P6.0z). Fixed in dfbbbcb0 (one `scanned` list drives tracker flags and numbering; footprint scans on-copy indices). Round 2 approved: no model that built before changes fingerprint or trajectory; the only behaviour change is a corrected (larger) footprint read reach for a named relation read in an on-copy index.

## D-133 P6.0u: remaining `@components` gaps and review nits (2026-10-04, P6.0u; coordinator, from the P6.0k2, P6.0e2, P6.0d and P6.0m3 reviews; amends D-084, D-088, D-081, D-080)

Amended by D-310: a component binding that reads only parameters builds; the rejection stays for a binding that reads an unknown.

- **Gap.** Measured on fe057508: MTK `tstops` and `assertions` on a component System (also in a subsystem) were accepted and ignored. Component bindings Potts cannot evaluate failed without naming the component (`y(t) = 2k`, `y(t) = 2z` → "cell/model variable `comp7₊y` has no initial value"; `initial_conditions = [y => 2k]` → "`2k` does not reduce to a number …"; `k2 = 2k` → "unknown symbol `k2` in …"; discrete `X(t) = !Y` → "`net7₊X` has no initial value"). An `x′` `UndefVarError` raised inside a hand-written (non-`@potts_model`) `@extend` base was relabelled with the outer model's (or another base's) description of `x`. `init` warned about `frozen_varies` even when a system defined `frozen_varies(sys) = false` on purpose. The temperature's `integral(Pre(x))` error had no location.
- **Rule.** (1) At `mtkcompile`, a component whose System (including subsystems) carries non-empty `tstops` or `assertions` is an `ArgumentError` naming the component and the field, like the F7 fields; an empty list is accepted. (2) Every rejected component binding (an MTK binding of a variable or parameter, or an `initial_conditions` value that is an expression), cell or model scope, continuous or discrete, is an `ArgumentError` naming the component ("component `c`" or the location "@components cells|model c") and the bound name, at build or at `PottsProblem`. Plain values and `guesses` are unchanged; missing values of the model's own quantities never mention a component. (3) An error raised inside an `@extend` base's constructor propagates as the base raised it: the extension's prime translation applies only to its own section code (a `@potts_model` base translates with its own description; a hand-written base's `UndefVarError` stays one); the extension's own primes and primes of names bound from a base are still translated. (4) `init` warns only when `remake_frozen` is overridden and `frozen_varies` is CorePotts' default method; a `frozen_varies` method defined outside CorePotts (also on a supertype, also `false`) silences it. (5) The temperature's `integral(Pre(x))` error ends with the location "in @sweep" (Metropolis and Barker). Generated code and fingerprints are unchanged.
- **Frozen acceptance** `p6_0u_components_gaps.jl` (freeze 272a6c73): 72 tests — targets per gap (8, 5 per scope, 3, 3, 2), negative and unchanged-message controls (a `@potts_model` base's own description, the extension's own and inherited primes, the default-`frozen_varies` warning, `integral(w)`, the `@equations` location, a Potts parameter without a default, F7 `continuous_events`), 7 fixture fingerprints pinned. On fe057508, 26 of 72 fail (all targets); a prototype (+28/−4) passes 72/72, and p6_0k, k2, e2, m3, am and d pass on it.
- **Known limitations (P6.0u review; not filed, D-134).** A discrete component with a lag of a lag (`C4(k) ~ C4(k-1) + C4(k-2)`) fails with "cell variable `comp₊C4ₜ₋₁` has no initial value"; numeric array parameters in a component (`@parameters pa[1:2] = [0.1, 0.2]`) fail early with `MethodError: Float64(::Vector{Float64})`. Both look pre-existing; a reproduction that needs either reopens it.
- **Review (P6.0u, approved, round 2).** The implementer narrowed the prototype's blanket binding rejection, which would have refused three things that work today (an unused bound parameter, a bound observed variable, an expression initial condition on an observed variable): only bindings of quantities Potts reads are rejected. Round 1 found that a bound parameter no component equation reads but the model reads as `comp.k2` still gave "unknown symbol … declare it"; let-through bindings are now recorded and any model read of one (energy, coupling, observed, constraint, drive, fold, update, temperature) is the binding error naming the component. `@extend` base errors use a per-call `Ref` and a `_BaseCall` wrapper (no global; base arguments evaluated outside it, so the extension's own primes in them stay translated); a prime error inside a closure the extension passes to a hand-written base is reported as the base's (accepted). `tstops` via public `get_tstops`/`get_systems`.

## D-134 Step 0 is frozen; reproductions start after P6.0g and P6.0o (2026-10-04, maintainer)

- **Decision (maintainer, verbatim intent):** "freeze P6.0; fingerprint corner cases go to P6.0z or are dropped as best-effort; after P6.0g and P6.0o, start the paper reproductions".
- **Applied (coordinator).** No new P6.0 rows; review findings outside an item's scope are noted in the item's decision or folded into P6.0z instead of filed. Items already in flight finish: P6.0c2, P6.0u, P6.0ax (a build failure, not a fingerprint case). Fingerprint corner cases (P6.0az, and any later ones) go to P6.0z: fixed there if cheap, else documented as best-effort; the fingerprint stays a best-effort guard against loading a checkpoint into a different model, not a proof. Deferred and not blocking Step 1: P6.0ac, P6.0ba, P6.0v4, P6.0v5; P6.0ae is settled within the Merks reproduction (Step 3). Order: P6.0g, then P6.0o (a large refactor; the earlier rows touch its files less once merged), then Step 1 onward. P6.0z runs after P6.0o and does not block the reproductions.

## D-135 P6.0g: kind classes (2026-10-04, P6.0g; coordinator, from the P6.0g test author; implements api-synthesis §2.2)

- **Gap.** `@kinds` takes only kind names (`name`, `name[frozen]`), and `cells`/`clusters`/`connectivity`/`Volume`/`Surface` take only integers, so a gate over several kinds is spelled `kind[x] == tip || kind[x] == stalk` at every site. Bauer 2009 (spec 05, friction 1) needs classes: the stroma is two collective cells (fluid, matrix), the medium owns no site, and every `old == 0` / `new != 0` gate is wrong there.
- **Rule.** `@kinds` accepts `name = (member, …)` lines (block or one-line form, anywhere among the kinds; they never shift kind numbers). Members are declared kinds or earlier classes, flattened in order. A class is usable wherever a kind list is: `cells(g)` (energy domain, `@divide`, `@components`, population folds), `clusters(g)`, `connectivity(g)`, `Volume`/`Surface(g; …)`, `Chemotaxis(…; kinds = g)`, mixed with kinds. `x ∈ g` / `x ∉ g` on a symbolic kind (`kind`, `kind′`, `kind[new]`, `kind[c]`, `kind[n]`) lowers at build to `(x == k₁) | … | (x == kₙ)` in member order (`!(…)` for `∉`): constant kind numbers, nothing allocated, so it runs on every backend, and a model with classes has the same generated code and fingerprint as the same model with explicit `||` chains. Declaring a class that no statement reads changes nothing. Classes are stored on the `PottsSystem` (not hashed; their effect is in the code) so `@extend` can bind them (`@extend endothelial = base = Base()`); an extension may restate a base class with the same members and add new ones; restating it with other members is an `ArgumentError` naming it. A class is not an index (`J[g, kind′]`, `γ[g]`: `ArgumentError` naming the class). `ArgumentError` at build: an empty class, a duplicate member (also after flattening), the medium as a member (write `kind[x] == medium || kind[x] ∈ g`), a member that is neither a kind nor an earlier class, a name clash (D-113 gains the category "kind class") or a reserved name. Operating points, layouts and `Wall` take kinds, not classes (a class there is an `ArgumentError` naming it). Future kind-list sites (`@transition`, `@create`, `no_extinction(kinds…)`) accept classes when they land. No DSL name or keyword is added: classes are declarations inside `@kinds`, and `∈`/`∉` are Base methods on a Potts-owned type (no piracy), so the DSL snapshot and the denylist are unchanged. `KindClass` is public, not exported (programmatic `PottsSystem(; kind_classes)`). Published fingerprints are unchanged. Coordinator: surface accepted as proposed (tuple syntax per api-synthesis §2.2, not the sketches' `[…]`/`@kind_classes`).
- **Frozen acceptance** `p6_0g_kind_classes.jl` (freeze 7ea25a46): a Bauer-style model (fluid and matrix as cell kinds, `ecm = (fluid, matrix)`, `endothelial = (tip, stalk)`, nested `mix = (ecm, tip)`) plus lifecycle, clusters and two `@extend` fixtures, each with the same generated code (Float64/Float32), fingerprint and trajectories (Sequential/Checkerboard, Float64/Float32) as its explicit twin; every gate site against a hand value or a plain-Julia oracle; ΔH self-check; negative controls (a class without stalk, misspellings, the medium, empty, duplicate and non-kind members, name clashes, class as a table index, class as an operating-point kind, conflicting `@extend`); P60gX and 7 published pins; Metal CPU = device (Float32). On 462b012a, 32 fail and 36 error of 92 (all on the gap); a prototype passes 336/336 (+1 Metal skip), and 340/340 with POTTS_GPU=metal.
- **Applied (coordinator, from the implementer and review).** A programmatic `PottsSystem(; kind_classes)` is validated at construction (kinds in `1:ncell`, no duplicate names or kinds, not empty, not a reserved or built-in name). `Chemotaxis(kinds = …)` takes a tuple mixing kinds and classes. `kind == g` and `kind != g` (either order) are `ArgumentError`s pointing to `∈`. Members are resolved when the macro expands, against this `@kinds`, earlier classes and names bound by an `@extend` written before `@kinds`. A restated base class must list the same members in the same order (the order is in the generated code). Layouts reject class names (Tiling, Scattered, Frame, InsertUntil `kind` and `into`, overlays, custom layers); an unknown non-class kind name is still accepted by `layout` (a model may be used only as a lattice) and rejected by `PottsProblem`. Classes are not hashed separately; their effect is in the generated code, so an unused class leaves the fingerprint unchanged and membership or member order changes it.
- **Review (P6.0g).** Two rounds (round 1: `kind == g` silently constant; members not checked at expansion, so a global integer could become a kind; layouts partly ignored class names).


## D-136 P6.0z scope: one frozen fingerprint suite (2026-10-04, maintainer; amends D-134)

- **Decision (maintainer).** Consolidate the fingerprint tests into one frozen suite, `lib/PottsModels/test/acceptance/fingerprint.jl`, as part of P6.0z. Move the fingerprint testsets out of p6_0p, p6_0aq, p6_0ar, p6_0as, p6_0at, p6_0ah, p6_0c2 (and the pin blocks in p6_0t, p6_0x, p6_0au, p6_0aw, p6_0av, p6_0u) into it, keeping every distinctness, checkpoint-refusal and cross-session check. Pin each published model's and fixture's fingerprint exactly once there; other frozen files drop their pin blocks. Re-freeze the touched files under this decision.
- **Applied (coordinator).** Also in scope: the pin blocks of p6_0ag, p6_0ax and p6_0g (merged or merging meanwhile), and any later frozen file that pins a fingerprint. "Pinned once" means one table of (system or fixture → value) in the suite; a file that needs a fixture's fingerprint for its own logic (e.g. "differs from the old pin", D-124) reads it from the suite's table or compares two builds, never a literal. Re-pins under future decisions then touch only the suite. The consolidation must change no fingerprint value: the suite's table equals the union of today's pins, and the run on the consolidating commit shows every moved check still fails on the commit before the fix it guards (spot-check one per decision via the decision's recorded base commit).

## D-137 P6.0o: `PottsSystem <: AbstractSystem`, its accessor contract and the property-read rule (2026-10-04, P6.0o; coordinator, from the MTK-native review; implements D-075 §0.1)

Superseded by D-256: `PottsSystem` is the W-lite container, which wraps a complete inner MTK `System`, a `PDESystem` and the Potts payload; D-259 and D-260 record how rules 1 to 4 changed.

- **Gap.** Measured on 33f681df: `PottsSystem` is a plain struct. MTK's `equations`, `unknowns`, `observed`, `complete`, `getmetadata`, `setmetadata` and `toggle_namespacing` are MethodErrors on it, and `ModelingToolkitBase.parameters` silently returns an empty list. `sys.λ` is a FieldError. `compose(sys, [x])` falls into MTK's varargs `compose` and recurses without end. `ODEProblem`, `JumpProblem` and `extend(sys, ::System)` are MethodErrors. Aqua finds one ambiguity (`_pre`, src/vocabulary.jl). Potts reads PottsSystem fields by property 357 times in src/ and ext/. Six frozen files (p6_0av, merks_2006_defaults, p6_0al, p6_0e2, p6_0am, p6_0t) read them in test code.
- **Rule.**
  1. `PottsSystem <: ModelingToolkitBase.AbstractSystem`, with the `System` field names MTK's supported accessors read (`eqs`, `unknowns`, `ps`, `observed`, `name`, `systems`, `metadata`, `namespacing`, `complete`) beside the Potts-owned fields. The field named `observed` keeps the Potts `ObservedEq` vector (a frozen test reads `getfield(m, :observed)[i].var`); the `observed` accessor and MTK's `getvar` are overridden to give `name ~ expr` equations. An all-fields positional constructor takes `checks` (default true; `false` skips the construction checks). The keyword constructor keeps its names.
  2. Accessors, documented in the `PottsSystem` docstring: `equations` is the `@equations` as written plus each component's equations namespaced `comp₊x` (Hamiltonian terms, drives, updates, rules and observed are not equations). `unknowns` is the declared state variables of every scope plus component unknowns namespaced, never ownership, kinds or built-ins, each name once (also on `mtkcompile(sys).sys`). `parameters` is the declared parameters plus component parameters namespaced. `observed` is `name ~ expr` per `@observed`. `nameof` is the model name. `getmetadata`/`setmetadata`/`hasmetadata` are MTK typed metadata; they survive `complete`, `mtkcompile` and `extend` and never enter code or the fingerprint. `Potts.parameters` and `Potts.variables` still return the model's own declarations.
  3. `sys.x` is the namespaced symbolic as in MTK (`sys.dc.y` → `pr₊dc₊y`). A completed or non-namespacing system returns the declared symbol, which keys the operating point. An undeclared name is an `ArgumentError`.
  4. Potts owns `complete` (same code and fingerprint, idempotent), `extend(::PottsSystem, ::PottsSystem)` and `show`.
  5. `compose` with a PottsSystem on either side (D-039), `ODEProblem`/`JumpProblem` on a PottsSystem or `CompiledPottsSystem`, and `extend` between a PottsSystem and a `System` either way are `ArgumentError`s naming the operation and the Potts route (`@components`, `extend`, `PottsProblem`).
  6. **Strict property reads (coordinator choice, option B of the test author's report).** Every internal read uses `getfield` or an accessor. A property name that is not a declared symbol or component behaves as in MTK (an `ArgumentError`), so a missed internal read fails loudly. User-facing reads get a public (not exported) accessor where the manual needs one: `Potts.lattice(sys)` (manual models.md). The six frozen files, and later `p6_0g_kind_classes.jl` (frozen after them; one `sys.kinds` read, coordinator), are re-frozen under this decision, with property reads replaced by `getfield` or `Potts.parameters`/`Potts.variables` and nothing else. Rejected: option A (`getproperty` falls back to the Potts field) — it deviates from MTK and hides missed reads.
  7. Generated code (raw text) and fingerprints are unchanged.
  8. Latency: `benchmark/p6_0o_latency.jl` in paired mode against a 33f681df checkout decides acceptance — cold and warm construction, `mtkcompile`, `PottsProblem`, and time to first MCS, each within +5 %. The absolute D-047 figure is reported, not gated (maintainer, 2026-10-04). The warm-MCS gate is unchanged.
- **Frozen acceptance** `p6_0o_abstract_system.jl` (freeze 9093098e): subtype and fields, accessors, namespacing, complete/extend/show, clear errors, Aqua, a source scan, and 25 code and fingerprint pins (published models in Float64 and Float32, nine fixtures). On 33f681df 38 fail and 46 error of 193 (every target); a stub passes 261/261 with identical pins.
- **Baseline** (33f681df, load average 6.5–8.6, medians of 5 fresh processes): time to first MCS GG 9.88 s, Wortel 10.22, Merks 10.40, OpenVT 12.49, Akeeb 13.62, Akeeb Float32 (D-047) 14.69 s — under 2 % margin to 15 s, so a quiet-machine paired run decides.
- **Applied (implementer, coordinator-accepted).** The questions this decision left open, as resolved on feat/p6-0o:
  1. The mirror fields `eqs`, `unknowns`, `ps`, `systems` are derived by the constructor from `equations`, `variables`, `parameters`, `components` (one object for `eqs`/`equations` etc.); values passed to a constructor for them are ignored. Changed by review SF3: `@set sys.eqs`/`sys.unknowns`/`sys.ps = …` (`ConstructionBase.setproperties`) sets the Potts field they mirror; setting `systems`, or `observed` to MTK equations, is an `ArgumentError`.
  2. `systems` holds only the `@components` systems, under their component names; on `mtkcompile(sys).sys` the components are bound into variables, so it is empty there and `unknowns` lists nothing twice.
  3. `observed(sys)` is the `@observed` quantities only (not the component systems' own observed equations).
  4. `extend` merges metadata as MTK does (the newest value of a key wins, the extension's over the base's; MTK's mutable cache entry dropped) and resets `complete`/`namespacing` to their defaults.
  5. Changed by review SF1: a key namespaced by the model's own name (`sys.x` of an uncompleted `sys`, `pr₊x`, also `Symbol("pr₊x")`, inside expressions, and `sys.dc`/`sys.dc.y` of components) means the declared quantity at every key site (operating point, `remake` `p`/`u0`, `getu`/`setu`/`getp`, `observe`, `prob[…]`/`sol[…]`, `solvers`), through one helper (`_localize`); a key namespaced by another name is an `ArgumentError` naming `complete(sys).x`. `sys.<name>` of a kind, kind class, vector quantity, relation, relationship or field is an `ArgumentError` naming that category. Vector quantities are reached through their components (`sys.w_1`).
  6. Two-argument `show` prints `PottsSystem <name>`.
  7. `compose(mtk, [mtk2, potts])` (a mixed vector) still reaches MTK's generic `compose` (a `convert` MethodError); catching it would need MTK's internal `collect_scoped_vars!`.
  8. The keyword constructor takes no `checks`; the positional one does. `PottsSystem` keeps `Base.@kwdef` (an explicit 29-argument constructor made the first `PottsProblem` of a session about 60 % slower to infer).
  9. JumpProcesses (owner of `JumpProblem`) and ConstructionBase (owner of `setproperties`) are direct dependencies, both already loaded by ModelingToolkitBase. `complete` is exported (MTK's function); `independent_variables(sys)` is `[t]`.
- **Follow-ups (P6.0z, D-134).** `Potts.parameters` vs `ModelingToolkitBase.parameters` share a name and differ for component models; duplicate Float64 pins here are merged into the D-136 suite.
- **Review (P6.0o).** Three rounds (round 1: namespaced `sys.x` keys behaved differently per site and crashed on observed quantities; `complete` not exported; `@set` on a mirror field a silent no-op; `extend` kept a stale metadata value. Round 2: keys namespaced by another model leaked through `getp`, `prob.ps`, `solvers` and expressions). Approved in round 3. Follow-up to P6.0z: a component's algebraic observed (`dc₊z`) gets the "namespaced by another system" error; it should say the quantity is substituted and suggest `@observed`. `@mtkcompile s; s.λ` on a `CompiledPottsSystem` is a FieldError (pre-existing).

## D-138 P6.1a5: core `Voronoi` replaces `VoronoiBall`; shapes, `RandomPoints`, `Center()`; shape clipping; StableRNGs leaves PottsModels (2026-10-05, P6.1a5; coordinator, from the P6.1a5 test author; amends D-057, D-091; implements initial-state-review §2 S2 and Q1/Q3/Q5, D-093's `layer_rng`)

- **Shapes (Q1).** Potts imports from GeometryBasics, explicitly and only, `HyperSphere`, `Circle` (= `HyperSphere{2}`), `Sphere` (= `HyperSphere{3}`) and `Point`, and exports them (coordinator: exported, not public-only — every tutorial loads Makie, which re-exports the same bindings, so `using Potts, CairoMakie` stays unambiguous, D-056). Not imported or exported: `Rect`, `Vec`, `Cylinder` (index boxes stay tuples of unit ranges), and GeometryBasics' `volume`, `area`, `direction`, `origin`, `radius`, `widths`, `centered`. GeometryBasics (compat `0.5`) is a Potts dependency; CorePotts does not depend on it. Shapes are Cartesian: the lattice's `embed` of the index (identity on square, `(q + r/2, r√3/2)` on hex). Membership is closed, with a relative rounding tolerance (amended after the P6.1a5 review: GeometryBasics' own `in` drops boundary sites at exact lattice distances on hex, where `embed` carries √3/2 rounding): site x is in s iff `norm(center − embed(x)) ≤ r·(1 + 1e-12)` for x or one of its periodic images — shapes wrap through periodic edges and clip at closed edges and the domain. Known clash: DomainSets (loaded via ModelingToolkit) exports its own `Sphere` and `Point`; `using Potts, DomainSets` needs qualified names (outside D-056's list; documented in the layouts manual).
- **`Center()`** (exported): the Cartesian lattice centre `embed((size .+ 1) ./ 2)`, as a pattern or inside a vector of points. A shape's own centre stays an explicit `Point` (Q8).
- **`RandomPoints(n; region = whole lattice, seed)`** (exported; region a shape or a tuple of ranges): n distinct in-domain region sites drawn by VoronoiBall's rule (sites in column-major order s₁…sₘ, `rng = layer_rng(seed)`, `i = rand(rng, 1:m)` redrawn while taken), in draw order. `ArgumentError` for n < 0, n > m, or a seed outside `0:typemax(UInt64)`; `remake(p; seed)` works. `replace` stays P6.3c's. `Potts.points(pattern, x) -> Vector{Point{N,Float64}}` is public, not exported.
- **`Voronoi(points; region = whole lattice, lloyd = 0, kinds, splits = :warn)`** (exported): one cell per generator, ids in generator order, `kinds` cycled. Fills medium only — paints the region's in-domain sites still medium, never cuts an earlier layer (Morpheus InitVoronoi); no `into` until P6.3c. Nearest generator, Euclidean in the embedding, minimum image on periodic axes, ties to the lowest generator; `lloyd = k` centroid moves (minimum image), each followed by reassignment; then D-063's one-piece repair under the geometry's nearest steps, wrapping on periodic axes. Report row `type = :Voronoi`, `requested = painted =` generators, `dropped` = generators with no site, `misses = 0`, `counted = painted`, plus `clipped`. `ArgumentError` for `lloyd < 0`, empty `kinds`, no generators, a bad `splits`, or a dimension mismatch. The VoronoiBall pins require VoronoiBall's floating-point procedure (index coordinates, accumulation order, box scan).
- **`VoronoiBall` removed, no alias (Q3, D-028).** `Voronoi(RandomPoints(n; region = ball, seed); region = ball, lloyd = it, kinds)` with `ball = HyperSphere(Point(embed(center)), radius)` reproduces VoronoiBall's σ and kinds at 8eb9d210 on closed lattices and domains, and on periodic lattices where no periodic edge cuts the ball (VoronoiBall clipped where a shape now wraps). `graner_glazier_aggregate` is byte-identical and built on it.
- **`clipped` (Q5; amends D-057, D-091).** U = index points (periodic axes reduced to `1:n`) in the shape; a shape layer's `clipped` = |U| − in-domain lattice sites of U. Sites skipped because an earlier layer owns them are not clipped. Every report row gains `clipped`: 0 for `Tiling`, `Scattered`, `Frame`, `InsertUntil` (Tiling `:clip` boxes not counted in this item, deliberately unfrozen). `record!(op; …, clipped = 0)`. `Tiling` keeps D-057's throw.
- **`Potts.layer_rng(seed[, stream])`** (public, not exported): `StableRNG(UInt64(seed))` or `StableRNG(_substream_seed(seed, stream))`; out-of-range seed → `ArgumentError` (D-093's planned wrapper). `akeeb_state` draws its clocks from `Potts.layer_rng(seed, :clock)`, byte-identical. StableRNGs leaves PottsModels' `[deps]`/`[compat]` and stays a Potts dependency; no PottsModels source names `StableRNG`; the guardrail's `_substream_seed` exception is removed.
- **Re-freeze (D-060 style; API and names only).** `p6_0w_substream_seeds.jl`, `p6_1a6_layout_protocol.jl` and `p6_2a2_akeeb_inventory.jl` import `StableRNG` from StableRNGs in the PottsModels test env (which gains the dependency); p6_0w's akeeb_state check also accepts a two-argument `layer_rng`; p6_1a6's VoronoiBall check names `Voronoi`.
- **Load order (P6.1a5 review).** GeometryBasics' `OffsetInteger` `convert` methods invalidate the symbolic stack when loaded before it (`using Potts` 4.8 → 6.2 s); Potts imports GeometryBasics after its other dependencies (4.9 s). Later dependencies go above that import. Upstream (GeometryBasics ≤ 0.5.13) still has the methods.
- **Ties.** Generator ties are broken in floating point toward the lower generator; on hex, rounding can break exact geometric ties (VoronoiBall's procedure, kept for the pins).
- **Follow-up.** `Scattered` and `InsertUntil` keep a direct `StableRNG(l.seed)` because p6_0w's frozen non-vacuity check counts ≥ 5 raw constructor sites; its next re-freeze should count `layer_rng` calls too, after which they switch.
- **No DSL change** (layouts are problem data, D-057). Spec sketch 11 still names VoronoiBall; the coordinator updates it at merge.
- **Frozen acceptance** `p6_1a5_voronoi_shapes.jl` (freeze 4546c611): exports/bindings with a clash control; dependency moves and a source scan; `layer_rng` and Akeeb clock pins; closed-membership hand counts (square, 3D, hex, corner, periodic, domain); clip and wrap; `RandomPoints` against an independent StableRNG oracle; `Voronoi` = VoronoiBall σ and kinds for 11 cases × 4 seeds and `graner_glazier_aggregate` unchanged for 8; a brute-force nearest-generator oracle with minimum image (negative control without the wrap); one-piece repair actually exercised; Lloyd (centroid share > 0.99 vs ≈ 0.84 without, a non-wrapping Lloyd fails); medium-only fill; `clipped` hand values. On 8eb9d210: 27 pass (regression guards), 15 fail, 38 error of 80, all on the gap; a stub passes 611/611 and the three re-frozen files pass on it.
- **Applied (implementer, coordinator-accepted).** A single `Point` is accepted as a pattern; `Potts.points(vector, x)` returns the given Points unchanged and `Voronoi` converts them through the inverse embedding; `clipped` for a tuple-of-ranges region counts the box's out-of-domain sites (no region → 0); Lloyd on periodic axes uses each site's nearest image and wraps a moved generator into [½, n + ½); non-finite or negative shape parameters and non-finite generator coordinates or any of magnitude ≥ 1e15 are `ArgumentError`s; the first search radius is `2(m/n)^(1/N)` (exact for any radius).
- **Review (P6.1a5).** Two rounds (round 1: hex discs lopsided at exact lattice distances; `using Potts` +29 % from GeometryBasics' load-order invalidations, failing P6.0o's +5 % time-to-first-MCS bound; hex tie wording). After the fixes: `using Potts` ×1.04, time to first MCS ×1.013–1.034 against 8eb9d210. Known limit: the membership tolerance is relative to r, so on hex lattices of order 40 000² small discs far from the origin can lose boundary sites again (unrealistic sizes; fix by scaling with the centre's magnitude if ever needed).


## D-139 P6.1b: boundary lengths by kind pair and the annealed copy are public Potts functions (2026-10-04, P6.1b; coordinator, from the P6.1b test author; implements R16's first slice under D-051 item 6)

- **Why a library function.** R16's sorting analysis (spec 09 §9.0, PRE §II D1) needs the boundary length of a state split by kind pair, and the same measurement on a copy annealed at T = 0 with the run's own energies (PRE p. 2134). Neither depends on a model. Under D-051 item 6 analysis lives in the docs unless it has library merit; these two do: a generic annealer must override the copy temperature whatever the temperature expression is (`remake(p = [:T => 0])` works only for a bare parameter `T`), and the boundary split is the exact decomposition of the contact term of `total_energy`, reading the compiled kind names and the contact relation. Both go next to `total_energy` in Potts, public, not exported (coordinator, Q1). Neither names a model.
- **Rule.**
  1. `Potts.boundary_lengths(prob, u = prob.u0; relation = nothing) -> Dict{Tuple{Symbol,Symbol},<:Real}`. A bond is an unordered site pair {i, i+o}, o an offset of `relation` (a RelationSpec resolved on the problem's lattice; `nothing` = the problem's contact relation); the neighbour lies inside the lattice and its domain (periodic axes wrap; closed axes and the domain edge do not); the two owners differ. Each bond counts once, with the relation's weight. It is credited to the kinds of its owners (medium = the first `@kinds` name); keys `(a, b)` with `a` declared no later than `b`; every pair is a key, zeros included; `(medium, medium)` is 0; two cells of one kind count under `(k, k)`; kind classes are not keys. For a model whose only energy is `contacts => J[kind, kind′]`, Σ J·L == `total_energy`. Square, hex and 3D; host only.
  2. `Potts.anneal(prob, u = prob.u0; mcs, seed = 0, alg = SequentialCPM()) -> state`: a new state, `u` after `mcs` MCS of `prob`'s copy dynamics with copy temperature 0 for every proposal whatever the temperature expression; everything else is the run's own (parameters, lattice, relations, proposal, acceptance law with its T ≤ 0 tie convention, full ΔH including drives — coordinator, Q3). Only copy attempts run, preceded each MCS by the derived refreshes the energies read (integrals and population-fold energy snapshots, i.e. the at-init phase; amended after the P6.1b review): no other MCS phases, rules, updates, lifecycle, ODE or field steps; an energy reading a cell variable maintained by an update block sees it frozen at `u`'s value (it relaxes the displayed data only — coordinator, Q2; fixed by this entry, not by a test). `u` and `prob` unchanged; deterministic in (prob, u, mcs, seed, alg); `mcs = 0` returns an equal copy; `mcs < 0` is an `ArgumentError`. Statistical, not bitwise, agreement with 09's recipe.
  3. Docs: new manual page `docs/src/manual/analysis.md` (boundary lengths and fractions L/ΣL as in PRE; the annealed-copy protocol; the energy identity as a worked check), in `docs/make.jl` and the API page. Fits, graph analysis, T1 counts and MSD stay in docs Julia or `PottsModels.Analysis` (api-synthesis §2.14).
  4. **Not in this item (coordinator):** the frozen 09 tutorial (D-072) keeps its own `bond_counts`/`annealed` helpers. It is pre-registered and its FULL run (P6.1d) is in progress on the current code; switching it to these functions is a later change under its own DECISIONS entry, after P6.1d's verdict is recorded.
- **Frozen acceptance** `acceptance/p6_1b_boundary_anneal.jl` (freeze d54c2ab1): hand-counted fixtures (square, weighted, hex, 3D; periodic vs closed), the energy oracle with J = 10^{0,3,6,9,12} so Σ J·L spells each count, agreement with 09's `bond_counts` and (8 seeds, 5 SE) its annealed measurement, a hole fixture filled at T = 0 under Sequential, Checkerboard and a `3θ` temperature, negative controls. Current tree: 1 pass, 2 fail, 24 error (all `UndefVarError`/`ispublic`); stub: 77/77.
- **Applied (implementer, coordinator-accepted).** `anneal` replaces `prob.seed` with its own `seed` (copies addressed from MCS 0; replica and repeat kept); a model bias term drops out at T = 0; `boundary_lengths` returns `Int` for unweighted and `Float64` for weighted relations, and an asymmetric relation is an `ArgumentError`; `anneal` works on any `CorePotts.PottsProblem` and takes no `backend`; a failed copy dynamics (non-finite ΔH) is an error, not a partial state. The implementation swaps the temperature and phases on a remade problem; no CorePotts or kernel change.
- **Review (P6.1b).** Two rounds (round 1: frozen population-fold snapshots and integrals, so ΔH was not the run's own; a failed run returned silently; the docs overclaimed a lower energy). Notes: stored integrals in the returned state reflect σ before the final sweep (only updates, ODEs and lifecycle read them, none of which run); the annealed copy's clock runs 0…mcs, not `u`'s time.

## D-140 P6.3a: shell topology values on every geometry, the soft E₀ drive, the `Global()` placeholder, `track = (:ΔH,)` (2026-10-05, P6.3a; coordinator, from the P6.3a test author; implements R4's local half and D-075's `track`; amends D-016 as D-075 states)

- **Shell values.** `ring_arcs`, `ring_cells` and `ring_medium` are defined on every geometry and read the target's neighbour shell: the 8 Moore sites (square 2D), the 6 hex neighbours (hex), the 26 Moore sites (cubic 3D). `ring_arcs` counts the pieces of `old`'s shell sites under lattice face adjacency (the arcs on a 2D ring); it equals `local_components` on every geometry and is 0 for the medium. Out-of-domain sites are neither medium nor a cell (as in P6.0aa); periodic axes wrap. The shell is fixed whatever the `neighborhood` (as TST's 8-ring). `connectivity(k; rule = :arc_or_pair)` and `connectivity(k)` therefore work in 3D. No new DSL name; the values are leaf primitives inside the read-1 footprint, so the checkerboard stride is unchanged. (No tool defines a 3D ring rule — CC3D's Connectivity is 2D-only — so the 3D shell is this project's definition.)
- **Soft E₀ drive.** An expression, not a new name: `@drive copy => E₀ * ((kind[old] == k) & !((ring_arcs <= 1) | ((ring_cells == 2) & (ring_medium == 0))))`, exactly TST's threshold shift under Metropolis (model-spec 01 §7.3); the `connectivity` docstring gives this form. Merks 2006 adopts it in P6.3d (D-050 M3).
- **`Global(; window = nothing)`.** A reserved DSL name, placeholder until P6.9: `window` is `nothing` or a positive `Int` (else `ArgumentError`). `components(x; scope = Global())` is a DSL name too; using it raises an `ArgumentError` at build ("global connectivity (`Global()`) is not available yet (P6.9)") on every algorithm. P6.9 replaces the error with the exact sequential BFS and the device design of api-synthesis §8.1 Q6; `window` stays on `Global`/`components`, never on `connectivity`. DSL snapshot gains `:Global`, `:components`, keyword `:components => [:scope]`.
- **`track`.** A keyword of `PottsProblem(sys, op, tspan; track = ())` and `remake(prob; track)`, resolved in Potts (D-046). Only `:ΔH` for now; any other name or a duplicate is an `ArgumentError` (per-term names wait for R18). It compiles into a new last field of `CPMFunction`, `track::TK` (`nothing` off, a generated callable on); the CPMFunction keyword constructor gains `track = nothing`; `DeviceFunctions` carries it. The accumulated quantity is each committed copy's `delta_H` (energy plus every drive), excluding the `bias` term and the acceptance law's offset. This differs from TST's SumDH, which excludes `conn_diss`; irrelevant for 01 F9 / V-C11 (the 2008 set has `conn_diss = 0`); under R18 a per-term track can exclude the E₀ term.
  - Sequential: `sequential_mcs!` adds `dH` (before `_effective_dH`) into a local `Float64` on accept and returns it beside `accepted`; `step!` adds it to `stats.accepted_ΔH`; exact after every step.
  - Checkerboard: two cache buffers (`nothing` when off): a per-colour scratch `dH::Vector{T}` (`maxsites`) and a lattice-indexed accumulator `acc::Vector{T}` (N), T the model scalar (Float32 on Metal). `propose_body!` writes `dH[j]` for an accepted proposal; `commit_body!` adds `dH[j]` into `acc[t]` only when the copy commits; no sub-cycle is zeroed, no atomics (one target per site per colour).
  - Reduction only at read points (a save, `integ.u`/`current_state`, `checkpoint`, end of `solve!`; the D-089 pattern): one reduction of `acc` into the host `Float64`, then `acc` is zeroed. No per-MCS sync; on the checkerboard `integ.stats.accepted_ΔH` may lag between read points. Float32 per-site sums span one save interval. Relaxed order (D-029).
- **Stats.** `PottsStats.accepted_ΔH::Union{Nothing, Float64}`: `nothing` off, `0.0` at `init` on; `merge` adds (`nothing` if either side is); checkpoints carry it; `reinit!` resets it to 0.0. Other `PottsStats` names unchanged (D-031 F-13).
- **Fingerprint (D-075's D-016 amendment).** Off adds nothing (every existing fingerprint and pin unchanged); on hashes `"track=(:ΔH,)"`, so a checkpoint loads only into an equally tracked problem.
- **`count`** (`CheckerboardCPM(; count = true)`) stays in P6.7; it will reuse the same scratch, commit-add and read-point reduction.
- **Performance.** Off: gate unchanged (≤ 5 %), zero allocations; `track`, `dH`, `acc` are `nothing` and the branches are type-level. On: the implementer measures it on `merks_100`/GG by A/B (expected < 1 % Sequential; about 1–3 % Checkerboard on CPU and Metal). Metal quiet MCS: 0 syncs and 0 transfers on or off (pinned).
- **Frozen acceptance** `p6_3a_topology_track.jl` (freeze 61369813): shell values against an independent BFS oracle on square, hex, 3D (Periodic, Closed) plus 3D hand fixtures; both connectivity rules on hex and 3D; the soft E₀ drive against brute force plus E₀ × an independent break indicator; the 3D soft-connectivity sibling (0 vs 70 split snapshots at E₀ = 1e4 vs 0); `Global` placeholder and its error; `track` against the oracle Σ accepted ΔH = Φ(end) − Φ(start) on Sequential and Checkerboard (offset 3 not accumulated), no other effect, fingerprints, errors, checkpoint continuation, `reinit!`, `merge`; Metal Float32 within 0.5 and 0 syncs per quiet MCS. On 6abfd43c: 372 pass / 2 fail / 35 error (all on the gap); stub 650 pass.
- **Applied (implementer, coordinator-accepted).** The track callable is an isbits CorePotts struct `TrackDeltaH{T}`, carried with the checkerboard buffers `(; track, dH, acc)` and passed to `sequential_mcs!` as an optional last argument — not in `DeviceFunctions` as the Rule says (amended in review round 3: with tracking off the checkerboard launches exactly the base `propose_kernel!`/`commit_kernel!` and `DeviceFunctions` keeps its base layout; separate `propose_track_kernel!`/`commit_track_kernel!` run when on). Custom tracks define the public `CorePotts.track_eltype` to run under `CheckerboardCPM` (a clear `ArgumentError` otherwise). The fold runs in `current_state` (saves, `integ.u`, `checkpoint`) and at the end of `solve!`. `track` accepts a Tuple or Vector of Symbols. `components(x; scope)` with any scope is an `ArgumentError` until P6.9. `anneal` does not track. Restoring a checkpoint whose tracking (on/off) differs from the problem's is an `ArgumentError` (hand-written problems have fingerprint 0, so the fingerprint guard alone does not separate them). A 13-argument positional `CPMFunction` constructor (`track = nothing`) is kept because the frozen `p6_0af_lifecycle_followups.jl` calls the old positional form.
- **Review (P6.3a).** Three rounds (round 1: crash on a checkpoint across tracking on/off; custom tracks failed on the checkerboard; round 3: the kernel rework, after a merge-check Metal A/B read merks_100 1.098 that did not reproduce — the unchanged commit measured 1.024 and its device LLVM and host allocations equal the base's). Off path at parity (CPU GG sequential A/B 0.983). Tracking on: about 0 % except GG Metal, ≈ +1.7 % in the comparable power state. The GG sequential gate drift (1.02–1.05 over recent merges) predates this item: medians are flat 25.3–26.5 ns/site since 8eb9d210; the baseline (24.84, set at d5bfd3dc) is tight for today's machine.

## D-141 P6.3c: `Eden`, a host-routine `Splits`, `RandomPoints(replace = true)`, `shortfall` (2026-10-05, P6.3c; coordinator, from the P6.3c test author; amends D-138; implements initial-state-review §2 (§5.8a TST seeding) and §4)

- **`RandomPoints(n; region, replace = false, seed)`** (amends D-138). Under `replace = true`, point k is `s[rand(rng, 1:m)]` (`rng = Potts.layer_rng(seed)`, `s₁…sₘ` the region's in-domain sites in column-major order): one draw per point, no redraw, so duplicates and `n > m` are allowed; `n > 0` with `m = 0` is an `ArgumentError`. `replace = false` is unchanged (the two rules agree up to the first repeated draw). `remake(p; replace)` works.
- **`Eden(points; rounds, region = whole lattice, kinds, seed, neighborhood = nothing, shortfall = :error, splits = :warn)`** (exported): TST `GrowInCells` (ca.cpp:1071-1163).
  - Seeding: any point pattern (as `Voronoi`); each point maps to index coordinates rounded half up, `floor(x + 1/2)` (`Center()` on 200² is (101, 101), TST's `sizex/2`), wrapping on periodic axes. Points in order; a point becomes a one-site cell if its site is in the lattice, in region ∩ domain and still medium, else it is not placed; coinciding points merge (first wins). `kinds` cycled over created cells; ids in creation order.
  - Growth: `rounds` synchronous rounds. Offsets `CorePotts.relation(nbh, lattice).offsets`, `nbh` = `neighborhood` or the lattice's own (TST grows with 8 neighbours even on a 20-neighbour lattice, P6.3e). Each round visits region ∩ domain sites in column-major order; a site is eligible if, at the round's start, it is medium with at least one neighbour owned by a cell this layer created. Each eligible site draws `j = rand(rng, 1:K)` from `rng = Potts.layer_rng(seed, :eden)` (shared by the layer; the `:eden` stream decorrelates it from a `RandomPoints` with the same seed) and joins the cell at `shift(x, offs[j])` at the round's end if that cell is one of this layer's cells as of the round's start. This is TST's law (uniform over all neighbours, copied only from a growing cell); skipping draws at sites with no growing neighbour changes only the stream, not the law.
  - Medium only, no `into` (as `Voronoi`, D-138; TST grows into medium only).
  - Report row `:Eden`: `requested` = points, `painted` = cells created, `misses` = requested − painted, `counted` = painted, `clipped` per D-138.
  - `ArgumentError`s: `rounds < 0`, empty `kinds`, a bad seed, `shortfall` or `splits`, a `neighborhood` that is not a `RelationSpec`, an empty point list, a dimension mismatch (at layout). `remake` works.
- **`Splits(layer, k; shortfall = :error, splits = :warn)`** (exported): TST `DivideCells` (ca.cpp:901-1002) as a host routine, sharing only the split geometry with the lifecycle's `AlongMinorAxis` (no `CPMState`, no trackers). `0 ≤ k ≤ 30`. It paints `layer` into its own report row (a delegating layer, D-091), then makes k passes.
  - Pass j visits the row's cells in id order as they stand at the pass's start; each cell with ≥ 2 sites is cut and its daughter (same kind) allocated right after the cut. Earlier layers' cells are never touched.
  - The cut: Cartesian site coordinates (`embed`); on periodic axes each site uses the image nearest the cell's first column-major site (displacement in [−n/2, n/2), ties to the lower image). c the centroid, C = Σ(p − c)(p − c)ᵀ, v the unit eigenvector of C's largest eigenvalue by CorePotts' 2D `AlongMinorAxis` rule (`(λ − C₂₂, C₁₂)`; if `|C₁₂| ≤ eps·(|C₁₁| + |C₂₂|)`, e₁ when `C₁₁ ≥ C₂₂`, else e₂); for a repeated largest eigenvalue, the first standard axis with a nonzero projection on its eigenspace, projected onto it; sign fixed so the first component with |vᵢ| > 1e-9 is positive. The daughter takes sites with d = (p − c)·v > 1e-9 · max |d| over the cell; sites on the plane, up to that relative tolerance, stay with the mother (TST's `j > aa2 + bb2·i`; amended after the P6.3c review — an exact Float64 `> 0` sent on-plane sites to the daughter in about a quarter of affected cells). A cell spanning more than half a periodic axis can be cut into pieces (the nearest-image unwrap is relative to its first site); deterministic, and reported by the one-piece check.
  - One-piece check: every cell of this row not in one piece under the lattice neighbourhood is recorded and counted once in the row's `splits`; `layout` warns after renumbering, naming the cell's final id ("cell N (kind k) of a Splits layer is not one piece …"), unless `:allow`, a later layer dropped the cell, or the overlay check already named it (amended after the P6.3c review: the warning used paint-time ids). In nested Splits a cell is counted once and the outermost Splits' `splits` decides whether it warns. `:allow` silences the warning, not the count. The overlay's "cut by a later layer" check (D-057/D-091) is unchanged.
  - Report row `:Splits`: `requested` = m·2ᵏ (m = the inner layer's cells owning a site), `painted` = the row's cells owning a site, `misses` = requested − painted, `clipped` = the inner layer's. `ArgumentError` for k outside 0:30 or a bad `shortfall`/`splits`; `remake(s; k)` works.
- **`shortfall = :error | :warn | :allow`** on `Eden` and `Splits` only (other layers keep their throws). Checked when `painted < requested` at the end of the layer's own paint: `:error` throws an `ArgumentError` naming the layer type, "shortfall", both counts and the remedy `shortfall = :allow`; `:warn` logs the same text and paints; `:allow` is silent. The report row is the same in all modes. Never inferred from `replace`; cells dropped by later layers are `dropped`, not a shortfall.
- **First `:allow` consumer:** 01b de novo, `overlay(Frame(:border; width = 1), Eden(RandomPoints(360; region = (2:199, 2:199), replace = true, seed); rounds = 10, kinds = [:endothelial], seed, shortfall = :allow))`, exercised by the frozen test and by a sibling/docs example in this item (coordinator: a consumer in code here, so `:allow` is not unused); its library home (Merks2008 layouts) is P6.3d. **Sprout:** `overlay(Frame(:border; width = 1), Splits(Eden(Center(); rounds = 50, kinds = [:endothelial], seed), 7; splits = :allow))` — 0–5 of 128 pieces are disconnected under Moore(1), as in TST, so P6.3d passes `:allow`.
- **No DSL change** (D-057). `Eden` and `Splits` clash with nothing exported in the depot (D-056's list, incl. Makie, SciMLBase, MTK, Graphs, DomainSets).
- **Open (spec).** Whether 01a (2006) used Eden seeding is spec 01's A-15, still open; it does not affect this item.
- **Frozen acceptance** `p6_3c_eden_splits.jl` (freeze e7af6d2f): `RandomPoints(replace = true)` against an independent StableRNG oracle (square, 3D, domain, periodic, hex, a wrapping shape region), duplicates, the shared stream prefix, `remake`; Eden hand fixtures (seeding and rounding, merging, a hole, closed and periodic strips), medium-only fill, region, domain, `clipped`; an independent Eden oracle on square, VonNeumann, hex and 3D (closed, periodic, domain, after an earlier layer) with a deterministic-growth control; stream-prefix, reach and determinism invariants; spec 01 §7.6 bands for de novo (357–360 cells, ≈ 47.6 px) and sprout (1 816–2 439 px); Splits hand cuts (box, isotropic tie, on-plane row, diagonals, hex rhombus 3/3 vs index-space 2/4, 3D, periodic unwrap), ids, kinds, conservation, earlier layers untouched, the one-piece warning and count, shortfall and argument errors. On 21683819: 4 pass, 13 fail, 26 error of 43, all on the missing surface; a stub passes 611/611.
- **Applied (implementer, coordinator-accepted).** LinearAlgebra (stdlib, already loaded transitively; no load-time change) for the N-D eigenvector; ties within 1e-9·λmax, projection nonzero above 1e-6; a cell with no site strictly on the positive side is not cut; Eden draws from a sorted candidate frontier (stream identical to the full scan: 670/670 against an independent oracle); non-symmetric neighbourhoods use negated offsets for candidates and forward offsets for eligibility.
- **Review (P6.3c).** Two rounds (round 1: on-plane sites sent to the daughter in Float64; warnings with paint-time ids). Against the freeze stub (which had the same on-plane bug) sprout moved 0–2 sites on seeds 4–7; frozen bands unaffected. Follow-ups: the on-plane tolerance's margin shrinks ~1/L² (risk only for cells ~3×10⁴ long); a Splits cell repaired into one piece by a later layer still gets the "not one piece" warning — re-check against the final σ before warning (fold into P6.3d, the first Splits consumer).

## D-142 Akeeb default μ = 24 confirmed; gate A5 closed (2026-10-05, maintainer)

- **Decision (maintainer, 2026-10-05, verbatim).** "μ = 24 for Akeeb". This confirms D-050 A5 (default μ changed from 30 to 24, pending confirmation since D-050).
- **Effect.** P6.2b's gate A5 is closed; reproduction 10 freezes with μ = 24 as the default.

## D-143 Reproduction 10 pre-registered: test and tutorial page frozen (2026-10-05, P6.2b; coordinator, from the P6.2b test author; after D-142)

- **What is frozen.** `lib/PottsModels/test/reproductions/10_akeeb.jl` (the reproduction test, the first file at the ROADMAP's `test/reproductions/` path; `runtests.jl` now includes `test/reproductions/*.jl`) and `lib/PottsModels/reproductions/10_akeeb.jl` (the tutorial page), freeze 894c5de0. Both carry spec 10 §5.2 as audited in §5.3 (12 READY rows, 3 PARKED); references verbatim from §5.3.4 and §5.2 (A per point and slice, B time course, C cluster composition); rules R1, R2, R3 as §5.3.3. Changing any target, tolerance, seed, n or run length needs a DECISIONS entry. This commit precedes the first FULL run.
- **Implementation surface.** `akeeb_observables(σ, kinds)` and `akeeb_observables(u)` (exported from PottsModels) implement O1–O8 in 1-based form: seed row y = 2, x ∈ 1:X−1, empty ids are not cells; returns `(; invasive, infiltrative, singles, fingers, detached, clusters, cluster_leaders, cluster_followers)`, a composite of `PottsModels.Analysis` primitives. Default μ = 24 (D-142).
- **SMOKE rows (binding in the suite).** V-A0 (n = 10 × 1 MCS, R1, with a before-any-sweep negative control); V-A1(a) exact over 10 layouts; V-A1(b) exact, P1 n = 4; V-A1(c) |mean − 578| ≤ 55 at n = 4 (≥ 5 SE from either edge under our 585.8 ± 18.7 per run, D-093); V-C1 (P7 n = 2) and V-C2 clusters = 0 (P8 n = 2), exact, with non-vacuity controls (P1 runs divide and form clusters); a λ control (P8's invasive area fails P1's R1); per-run invariants; the μ default; the O1–O8 oracles on hand-derived 12×8 and 80×30 fixtures.
- **FULL rows** (`POTTS_FULL_REPRODUCTION=true` or `REPRO=full`): V-A2 (48 tests) and V-A7 (P9), n = 10 per point; V-A11 (18 tests); V-A8 (clusters as units, floor 0; pooled leader fraction ±0.10); V-C2's mean ≤ 1 clause; V-A3/V-A4/V-A5 on the PP = 0.5 slice, 121 × 10 runs.
- **Readings.** V-C2's "mean ≤ 1" is tested as written, besides R1 at P8 (a zero reference allows max(3 s_B/√n_B, 1)). V-A8 mean size uses floor 0 (R1's count floor lists only singles, fingers, detached and clusters). Seeds: point Pk, run i = 10 000k + i; V-A0 = 100 000 + i; slice point j = 1 000 000 + 100j + i (one seed for state and stream).
- **SMOKE vs the spec's CI tier (coordinator).** The suite binds only the n-robust rows above; the rest of the spec's CI tier (9 points × 10 runs, ≈ 8 CPU-min) runs in FULL, to keep the suite's cost bounded.
- **Parked.** V-A6 (author question 1), V-A8 paper values (question 8), V-A9 (question 6). V-A10 reported as videos, not gating. D-050 variants A1 `leaders = :reassign` and A4 paper-definition observables are listed as planned in the deviations table, outside the V-targets.
- **Self-check (D-060).** With the released data on disk (POTTS_REFERENCES) the test checks the constants against A and B and the rules against the authors' own ensembles (R1 96/96 and 24/24; R2/R3/order/ratios on B and C). The spec's P9 infiltrative SD (2889; A gives 2888.46) is kept verbatim, so the transcription check allows one unit of the last digit (spec owner notified).
- **Gate.** The `akeeb_99x60` gate case uses the default μ; moving it to 24 changes the workload, so that case's baseline may be re-set in this item (D-068 anticipated it), with before/after numbers recorded.
- **Pre-freeze check.** Against a stub composite on current code every SMOKE row passes except the μ default; in the reduced page build every FULL row that was run is in band.

- **Applied (P6.2b merge).**
  - The default μ is 24.
  - `akeeb_observables` throws `ArgumentError` when no cell owns a site in the seed row; the authors' code would crash there too.
  - It rejects kinds other than `:leader` and `:follower`, and it reads the kind only of ids that own a site.
  - The `u` method reads kind code 1 as leader, which is specific to AkeebInvasion.
  - The docs page runs 701 MCS (the authors' MCS 700).
  - **The gate baseline is not re-set.** Measured in one process, alternating μ 30 and 24, the change costs ≈ 1% (seq 1.009, checkerboard 0.999, Metal 1.013). A re-baseline would only record machine drift. The 8-round `ab.jl` reading of 1.24 was mostly a per-checkout artefact; same-commit checkouts read 1.16 (P6.0bb).
  - Review: 2 rounds.

## D-144 Reproduction 09: the FULL-run margin is 60, with an isolation guard; V-PRE3 (b) unchanged (2026-10-05; coordinator, from the peer spec-owner ruling, spec 09 §9.4; amends D-072's margin ruling)

- **Finding.** P6.1d failed V-PRE3 (b) (t_p = 3200 against ≤ 10³). The cause is the fixture: with a 10-site margin on 247² periodic, aggregates drift and deform by ≈ 30 sites over 2×10⁴ paper MCS and touch their own periodic image, which turns light–medium bonds into light–light bonds. Peer diagnostic (3 starts of the FULL run, to 2×10⁴, run seeds 101–103): on 247² the light–medium fraction drops by ≈ 0.012 exactly at the save where a replicate stops having an all-medium row and column (replicate 1 at 4000, replicate 3 at 2×10⁴, replicate 2 never); embedded in 494² none drops, and the frozen rule gives t_p = 200, slope +0.0003 per decade (limit 0.0030): PASS. D-072's margin check ran only to 10³.
- **Change.** The page uses `MARGIN = 60` (347² for 1000 cells, the generator's default and the V-PRE14/15 minimum). A new FULL row, the isolation guard, requires an all-medium row and column at every save of every replicate; it is run validity, not a paper target, and a failure voids the verdicts read after the first touching save. The boundary-conditions deviation row, the variant-run prose and the changelog say so. **No target, tolerance, n or run length changes**; V-PRE3 (b) stays as frozen (spec 09 §9.1, §9.4).
- **Record.** P6.1d stays on record as a FAIL of V-PRE3 (b) with this cause. The next FULL run (≈ 2× the per-MCS cost) replaces it as the record for every row. The other rows read after ≈ 3000 in P6.1d (V-PRE1 @ 10⁴, V-PRE4 flatness, V-PRE5) moved by at most ≈ 0.004 and kept their verdicts.
- **Frozen file.** `lib/PottsModels/reproductions/09_cell_sorting.jl` is edited under this entry; its `frozen.toml` decision becomes D-144. Reported in the phase report (AUTONOMY §7.5) as a pre-registered failure explained after the run.

## D-145 P6.3b: `@boundary` per face and per site mask, `@schedule` as the phase order with the sweep and lifecycle as entries (2026-10-05, P6.3b; coordinator, from the P6.3b test author; implements R5 per api-synthesis §2.11–§2.12 and §6.4; amends D-035 as D-075 states)

Amended by D-257 (item 3): a mask is one rule in three forms (an identity row in the explicit steppers, the correction form in multigrid, lifted and eliminated in Krylov solvers), not a clamp after each explicit substep.

Amended by D-320: `@boundary`, `Dirichlet` and `NoFlux` are removed; field conditions and masks are written in the coupled `PDESystem`.

- **`@boundary <field> begin … end`.** One block per field; `<field>` must be a `(field)` variable, else an error naming it.
  - **Face entries:** `x | y | z => (low, high)`, each side `Dirichlet(v)` or `NoFlux()`.
    - A face value is a ghost value (01 F7, CorePotts' existing per-face rule). `Dirichlet(v)` sets the ghost to 2v − c, so the face value is reached midway; `NoFlux()` mirrors.
    - A closed axis with no entry stays zero flux, as today.
    - An entry on a periodic axis, or on an axis the lattice lacks, is an error naming it.
  - **Mask entries:** `sites(pred) => Dirichlet(v)` is a node value. It is set after every explicit substep: after the write and any `lower` clip, before the next rate evaluation. `pred` is re-evaluated from σ each substep, so the mask moves with the cells.
  - **Values** are numbers, parameters or parameter expressions; a parameter `remake` keeps `f`.
  - `Dirichlet` and `NoFlux` are new DSL names, added to `DSL_NAMES`. The boundary spec is hashed into the D-016 fingerprint. Nothing is model-named.
  - P6.3d's Merks 2006/2008 adopts `@boundary c begin sites(kind == border) => Dirichlet(0.0) end` and `@schedule fields, sweep`.
- **`@schedule a, b, …`.**
  - **Canonical names:** `before_mcs, sweep, after_mcs, fields, components, operators, lifecycle, end_mcs`. Each is accepted even when the model has no such phase.
  - **Default order.** No schedule means exactly that list, which is today's `step!` order. `fields` is the field PDE steps; `components` holds cell and model ODEs, discrete components and links.
  - **Placement rule.** Listed phases run in the listed order. Each unlisted phase, in default order, goes right after the last placed phase that precedes it in the default order (first if none). A schedule in default relative order therefore equals no schedule bit for bit.
  - **Errors**, each naming the offender: an unknown name, a duplicate, `end_mcs` not last, `before_mcs` after `sweep`, `after_mcs` before `sweep` (D-042's meanings are kept).
  - The schedule is hashed into the fingerprint after canonicalization to the full placed order.
- **`step!` restructuring (api-synthesis §2.12).** The sweep and the lifecycle become entries of the compiled static phase tuple (sentinels dispatched in `_run_phases`), and `step!` is one unrolled fold.
  - Hand-written CorePotts `Phases` (before/after/end/at_init) and CPMFunction's positional and keyword constructors keep today's meaning (frozen p6_0af and p6_0d call them).
  - The coordinator checks at merge: the gate unchanged on CPU, and Metal A/B ≤ 1.01 on the five gate models.
- **D-035 amended (D-075 §6.1).**
  - **Budget:** the lifecycle trigger readback on the host lifecycle path (on GPU already withdrawn by D-089), plus one device↔host round trip per declared host pass per firing.
  - **Host passes:** `Adaptive` ODE groups and `HostPhase` now. Later: `@convert`, `HostOperator`, `uptake`/`secrete`, host field solvers, and model-scope `contacts(rel)` folds.
  - A model with no host pass pays nothing, whatever its schedule. Each host pass is, or sits inside, a named `@schedule` phase. Reordering device phases is free.
- **Frozen acceptance.** `lib/PottsModels/test/acceptance/p6_3b_boundary_schedule.jl` (freeze 16793f89).
  - On 4e44381b: 16 pass, 9 fail, 17 error, 1 skip of 43, all on the missing surface.
  - Against a stub of CorePotts phases: 301/311; the 9 failures are the error-message and DSL-name checks.
- **Coordinator rulings on the test author's open questions.**
  1. **Axis keys.** `x`/`y`/`z` are read syntactically as keys inside the `@boundary` block, so they do not clash with a model variable `x`. Only full `(low, high)` pairs; a one-sided form can be added later.
  2. **Neumann.** `NoFlux()` only; a general `Neumann(g)` is deferred.
  3. **Hex lattices.** Face entries on a hex lattice are an error naming the lattice. Mask entries work on every lattice.
  4. **Initial state and `lower`.** Mask clamps are also applied to the initial state at init, so `sol.u[1]` satisfies them. A mask value below `lower` wins: the clamp is applied after the clip.
  5. **Multi-field block form.** Deferred to P6.11; only the per-field form now.
  6. **`components`** holds the cell and model ODEs, discrete components and links; `fields` is PDEs only. Named rules in a schedule are out of scope.
  7. **The placement rule** above is adopted.
  8. **The `before_mcs`/`after_mcs` restriction** is adopted.
  9. **Fingerprints.** Schedules equal after canonicalization fingerprint equal; the frozen file does not pin this.
  10. **`MerksVasculogenesis` is unchanged in this item.** The gate's Merks numerics are untouched; adoption is P6.3d.
- **Applied (implementer, reviewed in two rounds; coordinator-accepted).** Merged from feat/p6-3b (717e0a3c).
  - **Implementer deviations.**
    1. Mask clamps run inside the field-step kernel, reading the substep's state; no extra launch. Accepted, together with a compile-time error naming any mask predicate that reads the field it clamps, or a field still to be stepped in the same group.
    2. "One block per field" is not enforced: a second `@boundary` block for a field adds entries, and an axis given twice is an error. In `extend`, a field's entries replace the base's as a whole. Accepted; this relaxes the wording above.
    3. A `@boundary` on a field with no `D(c) ~ …` equation is an error. Accepted. Review added: a face entry on a field whose equation has no `Δ` is also an error.
    4. The order rules are checked on the placed order, which is slightly stricter than "listed together" (`after_mcs, before_mcs` is rejected). Accepted.
    5. The special-cased integral refreshes were replaced, in review round 1, by one rule on the placed order: after each σ-moving entry (sweep, lifecycle) and each block write, every integral read by a later entry is refreshed before the next refresh point. The default order reproduces today's refreshes bit for bit. Regression tests cover S1 (`sweep, components, after_mcs`), S2 (`lifecycle, sweep`) and S4 (`lifecycle, before_mcs, sweep`).
    6. For a scheduled model, `before_mcs`/`after_mcs`/`end_mcs` hold the phases grouped by role, for inspection only; `mcs` is what runs. Accepted.
    7. Public: CorePotts `GhostFace`, and the Potts DSL names `Dirichlet` and `NoFlux`. `default_order` stays internal.
  - **Review fixes.**
    - Mask clamps apply only to a fresh initial state (host init, fresh `init`, `reinit!`), never on checkpoint restore. Tested by an exact check: a checkpoint at MCS 4 resumed to 8 equals the uninterrupted run, under `fields, sweep`. `Potts.anneal`'s per-MCS path runs no clamp (documented in src/analysis.jl).
    - `Δ(c)` honours `@boundary` faces everywhere: in `@observed`, site energies, constraints and drives.
    - `step!` is one `Base.afoldl` over the MCS-order tuple, with no recursion and no non-leaf `@inline`; `_derived` is Base `filter`. `sum` and `foldl` with a closure allocated 16–480 B per MCS on SequentialCPM, while `afoldl` gives 0 allocations and 0 dynamic calls. `afoldl` is allowlisted in the CorePotts ExplicitImports check.
  - **Fingerprint.** The schedule is hashed only when its placed order differs from the default. Equal placed orders fingerprint alike (ruling 9, tested).
  - **D-035 cost, measured.** Under every order, Metal acceptance shows one sync per MCS with one `Adaptive` ODE, and 0 syncs, 0 transfers and 0 bytes with no host pass.
  - **Metal A/B.** The OpenVT residual of 1.07–1.115 came from the global Tuple type cache (P6.0bb), not from enqueue cost: host launches per MCS are unchanged.
    - At merge, the plain A/B read 1.055 for GG, 1.064 for Wortel and 1.062 for Akeeb; its same-commit controls read 1.002, 1.024 and 0.952.
    - Seeding the type cache equally on both sides gives (candidate / control): OpenVT 1.005 / 0.989, GG 0.869 / 1.026, Wortel 0.999 / 1.021, Akeeb 1.010 / 1.000. The plain A/B reads Merks 0.968 / 1.008.
    - The bar of ≤ 1.01 is met. Caching compiled HostKernels is filed as P6.0bc.
  - **Latency.** The cold-construct column moves with where the first full GC lands. Fresh-process `@timed` construction matches base (Merks, Wortel, GG), and time to first MCS is the stable measure.

## D-146 Full reproduction runs are offline, and their outputs are committed (2026-10-05, maintainer)

- **Rule (maintainer, verbatim):** "Full reproduction runs stay offline (run by hand on an idle machine, not in CI). After each one, commit the verdict table, the per-save time series (TSV) and a provenance file (commit, seeds, threads, wall time) to lib/PottsModels/reproductions/data/NN/, and put the video in a release asset or LFS linked from the docs page. Remember this for all reproductions."
- **How it is applied.**
  - The frozen page is not edited to export. The run wrapper appends a hidden export chunk through Literate's `preprocess`, which runs in the page's module after the last cell.
  - The chunk writes `verdicts.tsv`, the per-save `timeseries.tsv`, any page-specific TSVs and `page_meta.toml` (replicates, seeds, saves, threads).
  - After the run the wrapper writes `provenance.toml`: commit, page sha256, environment, Julia, threads, machine, start, finish and wall time.
  - The first use is P6.1f (`PottsWorktrees/p6-1f-out/run.jl`).
- **Video.** Git LFS is not installed. Videos go to a GitHub release asset linked from the docs page, and each first upload is confirmed with the maintainer.

## D-147 The OpenVT monolayer benchmark is adopted as a parallel track (2026-10-05; coordinator, from the peer session "Potts.jl models and publications" at the maintainer's request)

- **Goal (maintainer, relayed):**
  - "produce offline derived figures for the monolayer project in line with this benchmark. we ultimately want to include Potts.jl in that lineup";
  - "follow the manuscript whenever possible";
  - "recreate every simulation specific figure, and required simulation submission requirement";
  - "we should also include their initial benchmark of the Mechanical calibration on 1D cell chains";
  - the results go in the docs as offline files ("public is fine").
- **Spec.** `research/model-specs/15_openvt_monolayer.md` v3.
  - Source precedence: M > the G schema > the G implementations.
  - Conflicts C1–C17, the inventory F1–F8, T1, S1, S5 and A3, calibration P1–P12, targets V1–V8, gaps G1–G11 and author questions Q12–Q21.
- **Verified in v3.** The spring–dashpot reference was re-derived: k/η = 18.28166472147, and all 51 CSV rows match to 5e-13. `metrics.cpp` reproduces the committed `metrics.csv` byte for byte only with `-ffp-contract=off` (defect D11), so the Julia port avoids fused multiply-adds in its geometry. V4 was rewritten from the pooled consortium data. G7 (stop on a condition) already exists.
- **Plan.** ROADMAP Step 3b, P6.15b–j. Each item goes through the §7 loop. Pass bands are confirmed at each item's V-target audit before freezing. Consortium data stays outside the repo, read from `OPENVT_MONOLAYER_REPO`.
- **Outward actions.** Release-asset uploads and the consortium submission (P6.15j) are confirmed with the maintainer first.

## D-148 P6.15b: the F2 / Table S5 chain calibration is frozen (2026-10-05, P6.15b; coordinator, from the P6.15b test author; under D-147)

- **Frozen file.** `lib/PottsModels/test/reproductions/15_openvt_calibration.jl` (freeze 798fa811), from spec 15 v3 §4.2 P1–P12, §4.1 V6–V8 and gap G10.
  - The fixture rows and the SMOKE run are in the suite.
  - V6–V8 run under `POTTS_FULL_REPRODUCTION=true`, offline (D-146).
  - Rows that read G (54f375f) run only when `OPENVT_MONOLAYER_REPO` is set and are skipped otherwise. G data never enter git.
- **Surface.** Nothing in core changes.
  - The general piece is `Analysis.centroids(σ; periodic)`. It takes the minimum image relative to the cell's first site in column-major order and wraps the result into [1, n+1), as CorePotts `centroid` does.
  - In `Analysis`: `chain_centroids` (unwrapped at the largest cyclic gap), `chain_width(σ, cells; CD = 10)`, `crossing_time(t, w, level = 9)` and `relaxation_mse(t, w, T, ref_t, ref_w)`.
  - Exported from PottsModels:
    - `spring_dashpot_width(t; n, rate, pinned)`;
    - `OpenVTChain`, with kinds medium, compressed and relaxed, and parameters λ, T, A, A_c and J;
    - `openvt_chain(11 | 21)`;
    - `openvt_release(at = 100)`, a `DiscreteCallback` that switches `A_c` (no new mechanism).
- **Readings fixed by the freeze.**
  - P2 placement is Morpheus's: the box origin is size.x/2 − 27, 0-based, so the 11-chain occupies x ∈ 49:103.
  - P5: t = 0 is the state after MCS 100.
  - The V7 spreads apply at λ = 2 only.
  - The V8 plateau end is `crossing_time` at w̄₂₁(0) + 0.05.
  - P11 tolerances: printed digits to 5e-5, w(1) = 9 to 1e-7, and the CSV to 1e-6.
- **Test-author choices.**
  - Seeds: 1000λ + i (V6/V7), 21000 + i (V8), 90000 + i (SMOKE, 4 seeds).
  - Run lengths: 7·T_S5(λ) for the 11-chain and 10·T(2) for the 21-chain.
- **Checked before freezing.**
  - The spec's P9 MSEs and the V7/V8 spreads were recomputed from G with the frozen rules.
  - A minimal stub passes every tier. At 100 seeds it gives T = 297/156/111/77 MCS and MSE/S5 = 1.69/0.38/0.92/0.76.
  - At 16 seeds the λ = 1 MSE fails V7, so P7's 100 seeds are load-bearing.
- **Coordinator rulings on the open questions.**
  1. Morpheus's placement stands. P1 follows Morpheus, and the off-centre gap is one site.
  2. The homes and names stand. The chain helpers are general and stay in `Analysis` without an `openvt_` prefix.
  3. The two-kind encoding with a global `A_c` stands for the calibration fixture. The P6.15c growth model carries its own per-cell target.
  4. The V7 point bands apply at λ = 2 only, as frozen. Morpheus-J10's λ is author question Q12.
  5. No frozen tutorial page here; the docs page is P6.15i.
  6. The FULL run uses a D-146 export wrapper.
  7. P1b and the 200-MCS burn-in variant are run only if V6–V8 fail.
- **Applied (P6.15b implementation, 4b774b62).**
  - **P11.** The spring–dashpot reference is the exact eigenmode solution, not OrdinaryDiffEq, so no dependency is added. It is checked against a matrix exponential to 1e-12 for n = 2, 3, 11 and 21, with free and pinned ends.
  - **Sibling.** `OpenVTChain`'s generality sibling is `ScheduledRelease`, in `siblings.jl` (not frozen). It uses CC3D-style per-cell targets doubled in `@after_mcs`, closed in x.
  - **Periodic axes.** `centroids(σ; periodic)` also accepts a single `Bool` for every axis.
  - **Re-freeze under this entry.** `acceptance/p6_0v1_device_lifecycle.jl` (frozen under D-096) treats every exported uppercase function in PottsModels as a published model. It gains one builder, `:OpenVTChain`, on the 11-chain. The model has no lifecycle, so it enters only the set check. On CPU the file still passes and the Float32 build works. Every future exported model constructor needs the same one-line re-freeze; P6.15c's growth model is next.
  - **FULL tier.** It ran once on 4 threads in 14.5 s, and every V6–V8 row passes. T = 297, 156, 111 and 77 MCS for λ = 1, 2, 3 and 5. At λ = 2 the MSE is 0.38× Table S5. For V8, w₂₁ at 1/5/10 T is 15.96 / 19.28 / 19.89, and the plateau ends at 0.173 T. The D-146 recorded run is separate.

## D-149 P6.15d: the OpenVT analysis port is frozen (2026-10-05, P6.15d; coordinator, from the P6.15d test author; under D-147)

- **Frozen file.** `lib/PottsModels/test/acceptance/p6_15d_openvt_analysis.jl` (freeze 000d505a).
- **Surface.**
  - `PottsModels.Analysis.concave_hull(points; concavity = 2.0, length_threshold = 0.0)` is a general primitive. It computes the Graham hull of `metrics.cpp`, then concaveman, and keeps concaveman's vertex order.
  - The model-named composites are `openvt_metrics(path)` and `openvt_metrics(x, y, g)`, which return `(; N, r, A, C, w, g, C_rel, w_rel)`, plus `openvt_metrics_line`, `openvt_neighbor_histogram`, `openvt_inhibition_code(a, f; β, γ)` and `openvt_inhibition_fractions`.
  - File handling is `write_openvt(dest, format, data)`, `read_openvt(path, format)` and `openvt_filename(format; …)`, for the formats `:O1`–`:O6` and `:O6_neighbors`.
- **Headline acceptance.** The 25 Morpheus parameter-plane files reproduce the committed `metrics.csv` byte for byte.
  - The reference is `metrics.cpp` built with `-ffp-contract=off`. Clang 17 and gcc 15 agree with each other, and default contraction differs on all 25 rows.
  - The check runs only when `OPENVT_MONOLAYER_REPO` is set. No G data enter git.
- **D11 guard (always runs).**
  - Three integer-LCG point clouds must give the reference build's lines. The default-contraction build and a `muladd` port both fail them.
  - A source scan bans `fma`, `muladd`, `@fastmath`, `@simd`, `@turbo` and `evalpoly` in `src/analysis/*.jl` and the port's files. This binds **all** future code in `src/analysis/`: speed-tuned analysis code lives elsewhere.
- **Readings.**
  - C9: type 1 is inhibited iff !(a ≥ β), and type 2 iff !(f ≥ γ).
  - C8: g = (i == 0) when an O1 file has no `g` column.
  - O4 has no pandas index column and uses the population SD.
  - In O1–O5, floats round-trip exactly and NaN is written as `nan`.
  - O6 metrics fields use `metrics.cpp`'s format, and `t` uses `run_metrics.sh`'s `%.15g`.
  - The neighbour share is p = (100·count)/N, in that order.
- **Evidence.** A brute-force scratch port passed every tier before freezing: 184/184 with the repo set.
- **Coordinator rulings on the open questions.**
  1. **Exports.** PottsModels exports the `openvt_*` names and `write_openvt`/`read_openvt`. `concave_hull` is exported from `Analysis`.
  2. **Formats.** The symbol formats and the `:O6_neighbors` name stand.
  3. **O4 and O6.** The O4 layout stands, and O4 and O6 get no `openvt_filename` names.
  4. **Empty input.** `openvt_metrics` throws `ArgumentError` on empty input. This is unfrozen behaviour, and the implementer adds a test for it.
  5. **Exact ties.** The docs state that byte identity is proven only for inputs without exact ties. On perfect lattices, libc++ and libstdc++ break ties differently.
  6. **Platform.** The reference is arm64, where long double equals double. The port is Float64 everywhere, and the docs say so.
- **Amendment (review round 1, coordinator).** The port departs from `metrics.cpp` deliberately in two places. Spec 15 records both as defects (§3.6, "Potts does not copy them, it records them").
  - **D12. The Graham order is not a strict weak ordering when points are collinear with p0.** Rounding makes the orientation asymmetric: 0 one way, 3.6e-12 the other. The result then depends on the sort algorithm, and the "convex" hull can keep interior points.
    - Example: G's Artistoo frame `centroids_neighbors_mcs_1656.csv`. The first port kept input order and got w_rel 0.44, against C++'s 0.0155.
    - Potts uses an antisymmetric orientation test, nearer-first ties on a ray, and a strictly convex hull.
  - **D13. The reference's R-tree box distance is unreliable for near-parallel or axis-aligned hull edges.** It comes from the simplified parallel case of `sqSegSegDist`, so C++ prunes boxes it should search.
    - Example: G's TST frame `TST_beta_1.006_gamma_0_103480MCS.csv`, with C 867.369 vs 868.164. A tie-free jittered lattice shows the same.
    - Potts keeps its exact candidate search.
  - **Neither is ported.** There is no R-tree port and no `std::sort` port; libc++ and libstdc++ differ anyway.
  - **Byte identity is claimed only for the 25 frozen parameter-plane files and for tie-free clouds that hit neither defect.** The reviewer fuzzed about 600 such clouds with 0 mismatches. The docs say this in place of "character for character".
  - **O4** uses sequential sums, which can differ from numpy in the last ulp for ≥ 8 replicates. The "np.std" wording above means the population SD, not numpy's summation order.

## D-150 P6.15c: the OpenVT Table S1 model, a cell-scope contact fold, `randn()` and per-daughter draws, disc start, edge guard, cell-count stop (2026-10-05, P6.15c; coordinator, from the P6.15c test author; under D-147)

- **Frozen file.** `lib/PottsModels/test/acceptance/p6_15c_openvt_table_s1.jl` (freeze d1326174), from spec 15 v3 §2, §5 and §6 (G1, G2, G5, G6, G7, G11), and C3, C9, C13, C14, C16.
  - Also re-frozen under this entry: `acceptance/p6_0v1_device_lifecycle.jl` gains the builder `:OpenVTReferenceMonolayer` (24², σ_X = 0, so the window stays quiet; D-148 Applied rule).
- **Replace or variant (spec §5): a variant.**
  - The Table S1 model is a new published model, `OpenVTReferenceMonolayer`.
  - `OpenVTGrowingMonolayer` stays as the documented 2024 Artistoo set, pinned bit for bit: fingerprint 0xfcecc4612f387b5e and two 60-MCS trajectory digests.
  - The gate case `openvt_monolayer_100` and every existing fingerprint pin are untouched.
- **Surface: Potts DSL (general).**
  - **G1, the contact fold.** In cell scope, `count(pred for _ in contacts)` and `count(pred for _ in contacts(rel))` count the cell's unlike pairs: s in the cell and s′ ∈ R(s) inside the lattice, for which `pred` holds.
    - `pred` reads `kind′`, with the medium being owner 0.
    - `count(true for _ in contacts) == surface` on the contact relation.
    - It is exact after every copy and every lifecycle event, and maintained incrementally.
    - Models that do not read it pay nothing; their fingerprints are pinned.
  - **G2, per-daughter draws.** `randn()` follows `rand()`'s contract, keyed by (seed, MCS, cell, occurrence). A division state rule whose value contains a draw is evaluated separately for the parent and the daughter. Rules without draws are unchanged.
- **Surface: PottsModels.**
  - Exported:
    - `OpenVTReferenceMonolayer(; lattice = (1400, 1400))`, with the Table S1 values A₀ 50, λ 2, T 20, α 50/775, μ_X 2, σ_X 0.4, β = γ = 0 and J [0 10; 10 20]. Its cell variables are A_star, X and f.
    - `openvt_reference_state(; lattice, A₀)`, the G5 disc.
  - Not exported:
    - `openvt_snapshot(u; A₀, center)`, the O2 rows;
    - `stop_at_cells(n)`, for G7 and G11;
    - `edge_guard(margin; terminate)` and `Analysis.near_edge(σ, margin)`, for G6.
- **Readings fixed by the freeze.**
  - **Growth.** Once per MCS after the sweep, iff (volume / A_star ≥ β) && (f ≥ γ), using C9's ≥ and the current A_star.
  - **Division.** At volume ≥ X·A₀. Both daughters draw X at birth, redrawn while ≤ 0. The first cell's X is drawn before the first division check. σ_X = 0 is case (f).
  - **Disc.** Morpheus' `Sphere radius = R` centred at (L+1)/2: 52 sites on an even lattice, 45 on an odd one.
  - **O2.** The origin is at (L+1)/2, distances are in units of R = √(A₀/π), and f is computed from σ.
- **Checked before freezing.**
  - A stub on today's primitives passes everything except the three gaps: cost 2.7× against the ≤ 1.5 bound, per-daughter draws, and truncation (20 non-positive X).
  - The Metal block passes on the stub except the per-daughter check.
  - The doubling windows come from 16 + 16 stub seeds.
- **Coordinator rulings on the open questions.**
  1. **Variant.** As above.
  2. **G1 and G2 live in the core DSL and CorePotts,** being general: a per-cell incremental contact-count tracker with a kind predicate, recomputed on transitions; `randn()` in the vocabulary; per-daughter evaluation in lifecycle rules, device lifecycle included. These are core write sets: P6.3b, which restructures `step!`/phases and the vocabulary, merges first, and P6.15c rebases onto it. `count` and `randn` are new DSL names, added to `DSL_NAMES` with a justification.
  3. **Truncation is a DSL form, `randn(μ, σ; lower)`.** It is bounded rejection on the counter RNG: at most 64 attempts, each a new occurrence on the same key. Exhaustion sets the status word; no throw inside kernels. P(exhaust) ≈ p⁶⁴ is negligible for any lower bound under ≈ μ + 2σ. A "redraw next MCS" sentinel is not acceptable, because M draws at birth.
  4. **Performance.**
     - The frozen bound is 1.5×, against an expected 1.05–1.2× a surface-only model.
     - Models that do not read the fold must not regress: the gate and its fingerprints check this.
     - At merge the new model gets a gate case on a small lattice; the coordinator sets its baseline.
     - `stop_at_cells` and `edge_guard` take `every = k` (default 1). On Metal, each check is one host read per k MCS, declared as a host pass under D-145's budget.
  5. **Base RNG calls.** The DSL rejects any Base RNG call it does not implement (`randexp`, `rand(range)`, `randn(dims…)`, …) with an error naming it. A Base RNG call never silently becomes a build-time constant again. The implementer adds a guard test (not frozen).
  6. **The O2 round-trip row** stays `@test_broken` until P6.15d merges. It runs afterwards; the coordinator checks this at the later merge.
  7. **The implementer also adds** a sibling in `siblings.jl`, a `runtests.jl` entry, the `test/gpu.jl` include, and the gate case.
- **Applied (P6.15c implementation).**
  - **G1 in CorePotts.** `ContactCount(column, relation, mask)` is one tracker, an `Int32` cell column. Bit `k` of `mask` counts partners of kind `k`; the medium is kind 0, and a model may have at most 63 kinds. `commit_contact_count!` updates the target's neighbours atomically, so it is safe under the checkerboard and on the device.
    - The trackers of a problem travel as `relations.contact_counts::ContactCounts`. The lifecycle recomputes them in full on every event round: the host planner in `_rebuild_trackers!`, the device planner in two staged kernels or inside the fused kernel (no new barrier).
    - A problem without folds has no `contact_counts`. Its generated code, fingerprint and step path are unchanged.
  - **G1 in the DSL.** `count(pred for _ in contacts[(rel)])` is a cell quantity named by content (`contacts_<rel>_<hash of pred>`), so equal kind sets share one tracker. `pred` may read only `kind′` and constants. A `cond` (`… if kind′ == B`) folds into the kind set.
    - Allowed in cell updates, division conditions, cell observeds and populations over cells. It is rejected by name in energies, drives, model and site updates.
    - The relation must be declared, symmetric and exclude the origin. Its radius enters the copy footprint, because the commit writes the target's neighbours.
    - Pair weights are ignored: it counts pairs.
  - **G2.** `randn()` follows `rand()`'s contract: Box–Muller on one `draw` (cos branch), at a new occurrence stream. `randn(μ, σ)` is `μ + σ·randn()`.
    - `randn(μ, σ; lower)` accepts `x > lower` and tries at most 64 times, at local indices 0–63 of one address. On exhaustion it returns `NaN` and sets `STATUS_DRAW_EXHAUSTED` in a model status word.
    - The status word is `st.model[Symbol("#status")]`, a 1-element `UInt32` array present only in models with a bounded draw. `_check_status!` reads it at saves and at the end of the solve, and fails the run with `ReturnCode.Failure`.
    - A division rule whose value draws is evaluated twice, once in the parent's environment and once in the daughter's (`entity = daughter`). Rules without draws are unchanged.
  - **Ruling 5.** `rand(…)` with arguments, `randn(dims…)`, `randexp`, `shuffle`, … and `Random.`/`Base.`-qualified forms are rewritten at macro time into an error that names the call ("`rand(1:6)` is not available in a model"). The guard test is `test/draws_folds.jl`.
    - `DSL_NAMES` gains `count`, Base's `count` except over `contacts`, and `randn`. `DSL_KEYWORDS` gains `randn => [:lower]`.
  - **PottsModels.**
    - `OpenVTReferenceMonolayer`, `openvt_reference_state` (exported), and `openvt_snapshot`, `stop_at_cells`, `edge_guard` (public).
    - `Analysis.near_edge`.
    - On a device, `edge_guard` caches a frame mask and does one masked `mapreduce` per check.
    - PottsModels gains a direct SciMLBase dependency, for `ReturnCode` and `terminate!` with a code. Every other worktree's Manifest needs a `Pkg.resolve()`.
    - Sibling: `KindInhibitedGrowth` (siblings.jl). It uses two kinds, a fold over `vn` with a per-kind predicate, and `θ => 1.5 + rand()` per daughter.
  - **Gate.** New case `openvt_reference_100`: a 6 × 6 colony of 7 × 7 cells, σ_X = 0, capacity 128. Proposed baseline: sequential 20.12, checkerboard 19.60 and Metal 72.08 ns/site (this run). The coordinator sets it.
  - **Cost (frozen G1 bound 1.5×).** Fold over surface: Sequential 1.12–1.14×, Checkerboard 0.86–1.07×.
  - **Gate and A/B (vs 30c39601).** The CPU gate flagged `graner_glazier_72.sequential` at 1.054 against the recorded baseline. A paired CPU A/B gives 0.997 (8 rounds), so this is machine drift; no model without a fold changes code.
    - Metal A/B, 8 rounds, fastest medians: Graner 1.033, Wortel 0.954, Merks 0.857, OpenVT 2024 0.622 and Akeeb 1.018. The Merks and OpenVT figures are below 1 only because of power-state artefacts (P6.0bb).
  - **Latency (P6.0o, D-137, paired with base).** The first run showed a cold `PottsProblem` +19–22 % on Akeeb. The cause was new `_walk` specialisations: each closure capturing a different op function compiled a fresh walk.
    - The fix: one shared walker, `_has_any_op(x, ::Vector{Any})`, and a `_has_bounded_draw` without splatted generators.
    - After the fix, to_first_mcs is 0.98–1.02 on every case, and `problem` is 1.02–1.04 except Akeeb Float32 at 1.13.
    - mtkcompile ratios (up to 1.18) are within noise. A six-pair cold `mtkcompile` A/B on Akeeb is equal: base 0.245–0.283 s, this 0.257–0.272 s.
- **Merged (coordinator, 2026-10-06).** The `openvt_reference_100` baseline is set from the merged tree: sequential 19.55, checkerboard 19.20, Metal 72.03 ns/site. The SciMLBase dependency is in; other worktrees need `Pkg.resolve()`. The reference model joins the PottsModels compile workload (D-047). The latency residuals are accepted as reported. The merge checks are in PROGRESS; the Akeeb CPU paired A/B and latency run on the PC (D-157).

## D-151 Reproduction 09: V-PRE5's one-cluster clause is kept as frozen; late-stage coarsening is an open deviation (2026-10-05; coordinator, from the peer spec-owner ruling, spec 09 §9.5)

- **Finding.** P6.1f (D-144 fixture, isolation guard clear) failed V-PRE5's one-cluster clause: the mean largest dark-cluster share at 10⁴ is 0.815, against ≥ 0.90. Per replicate the value is bimodal: 4 of 10 replicates are ≥ 0.99, the rest 0.51–0.90. A peer diagnostic used 6 independent seeds, each from the Voronoi start and from its paper-relaxed copy, to 2×10⁴. It gives mean shares of 0.75 / 0.72 at 10⁴, 0.79 / 0.72 at 13 500 and 0.81 / 0.80 at 2×10⁴: neither the start nor the reading time rescues the clause. PRE's t = 1 fractions match a dark share of 0.50, so the type fraction is not the cause either. Dark cells have no medium contact from ≈ 320, so P6.1d's 0.905 was not inflated by the periodic image; the two runs differ by ≈ 1 SE.
- **Ruling.** No change to the target, tolerance, n or run length. The FAIL stands. Up to 10³ the ensemble matches the PRE run. After 10³ both published runs coarsen faster than almost all of our 22 replicates: PRE's heterotypic 0.050 at 10⁴ equals our minimum (0.0504), and PRL's 0.040 is below it (≈ 0.004 under exchangeability). The page records this as an open deviation ("late-stage coarsening") with an author question. An ensemble-mean bound on a bimodal single-run observable was a weak pre-registration. Amending it after the FAIL would be a post-hoc fit, so it is a lesson for future specs, not a change here.
- **Escalation.** Science question for the phase report (AUTONOMY §7.5): a frozen row fails for a reason that looks like the paper's run (or an unidentified model difference), not the code. Author question added to README §5, Glazier item 5, and to the page's §6.
- **Frozen file.** `lib/PottsModels/reproductions/09_cell_sorting.jl` gains, as text only, one deviations row, one §6 question and a changelog row; its `frozen.toml` decision becomes D-151. No verdict code changes.
- **Evidence** is committed under `docs/design/research/model-specs/evidence/09_v-pre5/`: the diagnostic scripts and their TSV.
- **Follow-up** is ROADMAP P6.1g. Measure the distribution of the time to a single dark cluster over ≥ 20 replicates against the paper's ≈ 5000, then test the untested candidate causes: T against the effective line tension, the V-GG6 size difference, and the aggregate size.
- **P6.1g outcome (2026-10-06; 192 FULL-size runs on the PC; record `data/09/p6-1g-2026-10-06/`).** The bounded pass (D-156) is done. V-PRE5 stays a reported deviation.
  - **Time to a single dark cluster is not the real gap.** Pooled over 72 runs: single by 5000 is 0.36 ± 0.06, single by 10⁴ is 0.47 ± 0.06, and the paper's run sits at about our 40th percentile. The frozen ≥ 0.90 ensemble bound is met by a 10-seed set with probability ≈ 0.075, so it is a property of the model, not of the seed set; 20 fresh seeds match the baseline.
  - **What is off is late F_dl.** It reads 0.0712 ± 0.0013 at 10⁴, against PRE 0.050 and PRL ≈ 0.04 (both inside V-PRE1's widened envelope, so V-PRE1 passes).
    - Fully sorted runs (one dark cluster, no light inclusions) read 0.054 ± 0.002. The excess comes from runs that are not yet fully sorted.
  - **Candidate causes.** Paired scans with 16 replicates per point:
    - **Temperature** is a strong, monotone sensitivity: at T = 14–20 every run is single by 2×10⁴, and early F_dl stays inside the envelope. It does not bring F_dl(10⁴) to the paper's value, and the paper states T = 10. A sensitivity, not an identified cause.
    - **Equal cell sizes:** not the cause.
    - **Aggregate size** (500 or 1500 cells): not the cause.
  - **Deviations-table row (D-154).** "V-PRE5 one-cluster share: ours 0.816 ± 0.022 at 10⁴, paper ≥ 0.90 (one run); suspected cause: slower late coarsening, with temperature scale a sensitivity; author question pending (Glazier, PI sheet)."
  - **Follow-up.** V-PRE7 (the T = 40 plateau and T = 80 disintegration) is pre-registered but not on the page. It would check our temperature scale independently (P6.1h).

## D-152 Spec 10 P9: the infiltrative-area SD is 2888, not 2889 (2026-10-05; coordinator, from the peer spec-owner check; amends D-143's frozen constant)

- **Finding.** Dataset A (`invasion_metrics.csv`, (2, 24, 1.0), n = 10, sample SD) gives 42655.55 ± 2888.46, but spec 10 printed 2889. The spec owner rechecked every P1–P9 mean and SD at printed precision, and this is the only difference.
- **Change.**
  - The spec now prints 2888 and carries a dated correction note.
  - In the frozen `lib/PottsModels/test/reproductions/10_akeeb.jl`, the P9 constant is now 2888 and the tolerance comment is reworded.
  - The one-unit tolerance stays as frozen; tightening it to half a unit is not part of this change. No verdict changes.
  - The test file is re-frozen under this entry.

## D-153 P6.3d: `Merks2006` and `Merks2008`, the `merks_state` port, and reproduction 01 frozen (2026-10-05, P6.3d; coordinator, from the P6.3d test author; implements D-050 M1–M11, D-087, P6.3e; after D-145)

- **Frozen.**
  - `acceptance/p6_3d_merks_split.jl` and `test/reproductions/01_merks.jl` (freeze 7619227b).
  - The page `reproductions/01_merks.jl` (re-frozen in 38d1d44e with field videos).
  - `acceptance/p6_0v1_device_lifecycle.jl` is re-frozen here, gaining builders `:Merks2006` and `:Merks2008` (D-148 rule).
- **Surface.** As pinned in the header of `acceptance/p6_3d_merks_split.jl`. Kinds are `medium endothelial border[frozen]`, and parameters are in lattice units per MCS.
  - **2006:** Δx = 2 µm, 30 s per MCS, Dc 0.75, α = ε = 5.4e-3.
    - `rule = :soft | :hard`. Soft uses the D-140 E₀ drive; hard uses `connectivity(endothelial; rule = :arc_or_pair)`.
  - **2008:** α = ε = 0.03.
    - `mode = :extension_retraction | :extension_only`.
    - NeighborOrder(4) for contacts and copies, with a 2-site frame (P6.3e).
    - No field before `t_relax` = 100.
  - **Both models** adopt D-145's `@boundary c begin sites(kind == border) => Dirichlet(0.0) end` and `@schedule fields, sweep`.
  - **Layout helpers:**
    - `merks_layout` and `merks2006_layout`, with a 1-site frame;
    - `merks2008_sprout` and `merks2008_denovo`, with a 2-site frame on 202² and Eden growth on Moore(1).
- **The D-087 port.**
  - `merks_state(kw…) == layout(merks_layout(kw…), lattice)`, where `merks_layout` is `Scattered(n, (side, side); region = (off+2):(off+R−1), gap = 1)`.
  - It reproduces the former loop draw for draw under StableRNG.
  - The default `side` stays 10 (D-137). D-087's "(7,7)" predates D-137's 2006 defaults.
- **Splits (the D-141 follow-up).** `layout` re-checks a Splits cell against the final σ before warning.
- **Reproduction 01.**
  - V-target audit:
    - READY: V-E1, E5, E6, E10; V-C1, C2, C3, C4, C5, C7, C9, C12.
    - PARKED: V-E2–E4 (morphometry, A-18, G12), E7, E8, E9; V-C6, C8, C10, C11.
  - SMOKE and FULL tiers.
  - Seeds are pre-registered in the test file.
  - The time convention is TST's loop counter, which includes the 100 relaxation MCS.
  - FULL runs offline (D-146), about 20 CPU-h, with outputs to `reproductions/data/01/`.
  - The page records cell videos and Fig.-4-style field videos (log grayscale c, isolines, cell outlines) for the 2006 network and the 2008 CI sprout, each ≤ 5 MB in reduced mode.
- **Measured deviation.** TST's split field step against our unsplit step: 0.11 % of max c over one MCS on a developed sprout.
- **Early FULL signal (pre-registered, not a target change).** The CI sprout's compactness is 0.39–0.43 at 5000 MCS. That is near V-C3's low plateau (0.35 ± 0.07) and may fail.
- **Checks before freezing.**
  - On 04ed45b5 the freeze fails for the right reasons.
  - Against a stub on 04ed45b5 + feat/p6-3b:
    - acceptance 1091/1091;
    - p6_0v1, p6_3c and merks_2006_defaults green;
    - SMOKE green in 106 s;
    - the page builds, 6 PASS.
- **Coordinator rulings.**
  1. `MerksVasculogenesis` stays unchanged with its gate case and pins. Its start changes through the port: re-measure `merks_100` and re-baseline only if it fails. Retiring it is a separate later item. `Merks2006` and `Merks2008` get gate cases at merge.
  2. Parameter names follow the paper and spec sketch (A, χcM, χcc, α, ε, t_relax). Paper fidelity outranks consistency with older models.
  3. The V-E5/E6 classification time is frozen at 48 h and is an author question (page §6).
  4. The network and lacuna measures are ours: share ≥ 0.9 and ≥ 3 enclosed medium regions of ≥ 10 sites.
  5. L 50 vs 60 stays an author question.
  6. P6.3d merges after P6.3b. Whichever of P6.3d and P6.15c merges second rebases the p6_0v1 builder dict.
  7. The implementer updates the non-frozen users of `merks_state`: `mechanisms.jl` vasculo seeds, `test/gpu.jl`, `test/ports/symbolic_models.jl`, `docs/paper_runs/merks_vasculogenesis.jl`, siblings and `runtests.jl`.
  - **Merge with monorepo (coordinator, 2026-10-06).** `p6_0v1_device_lifecycle.jl` is re-frozen with both D-150's `:OpenVTReferenceMonolayer` and this entry's `:Merks2006`/`:Merks2008` builders (sha 19fa0ecb…). D-156's Merks rulings (the TST ring rule at a closed edge, the Figs 5/7–10/12/13 targets through M7, both clocks) and D-155 (48 h and L ship provisional) apply to this item.
- **Applied (implementer 7df247e1 and 6e28cbd4; coordinator re-freeze c7845c0a; review APPROVE; merged 2026-10-06).**
  - **What landed.**
    - `Merks2006` and `Merks2008`, with `merks_layout`; `merks_state` rebuilt on `Scattered` (D-087 equality holds); `merks2006_layout`, `merks2008_sprout` and `merks2008_denovo`.
    - The `Splits` warning re-check in `src/layouts.jl` (a D-141 follow-up).
    - Two siblings and gate cases `merks2006_100` and `merks2008_202` (`t_relax = 0`, so the field is timed).
    - The compile workload; it uses `side = 5`, since 2 boxes of side 10 on 24² are nearly infeasible for random sequential placement. Every documented size places fine; jamming starts only around n ≈ 520 at 500².
    - `Random` is dropped from PottsModels' dependencies.
    - No new DSL names. The 2008 relaxation is `D(c) ~ ifelse(mcs >= t_relax, …, 0.0)`. Chemotaxis is an explicit `@drive` matching ca.cpp:264-274.
  - **Re-freezes under this entry (AUTONOMY §7.3.1).**
    - `p6_0v3_launch_fusion.jl` Merks checkerboard digests, re-pinned because the D-087 port starts from Scattered's StableRNG stream instead of MersenneTwister:
      - Float64 `(0xf1d750bea912b50c, 0x5600efddf14d35a6)` → `(0x2aba158700292a8c, 0xb15865e4b5748ee9)`;
      - Float32 `(…, 0x2b64b4f3b29d28e5)` → `(0x2aba158700292a8c, 0x6529835b3477095c)`;
      - recomputed independently by the reviewer on the PC, and repeatable;
      - the Metal = CPU-Float32 assertion is re-verified in P6.0bi.
    - `p6_0w_substream_seeds.jl` RNG-site non-vacuity bound 5 → 4. Only the merks `MersenneTwister` site disappeared; it now draws through `Scattered`.
    - New sha256: p6_0v3 `e811441a…`, p6_0w `70638191…`.
  - **Deferred.**
    - The P6.0ae core ring-rule change stays with P6.0ae: frozen `p6_0aa` asserts the current rule. Both Merks models already match TST, because their frame is a real cell that counts in `ring_cells`.
    - The 01b figure targets, the four-column table, the outlines and the clocks go to P6.3f.
  - **Measured on the PC** (CPU, pinned single core).
    - Gate: `merks_100` sequential / checkerboard reads 0.999 / 0.997 against a881ba46.
    - New-case PC numbers: `merks2006_100` 230.03 / 230.34 and `merks2008_202` 233.30 / 236.14 ns/site. These are not yet in `baseline.toml`, which holds Mac rows until P6.0bb keys it by machine.
    - Latency to first MCS: 1.003–1.007.
    - Full PottsModels suite on c7845c0a: 18118 pass, 0 fail, 50 broken.
  - **Review corrections.** The frozen page's "Attempts per MCS" row is wrong. CorePotts makes `nmobile` attempts per MCS: 39204 = 198² on a 202² Merks2008 run, exactly TST's `(sizex−2)(sizey−2)`. That is not a deviation; P6.3f drops the row and fixes the Units paragraph.
  - **Deviation rows for P6.3f** (D-154 form). Each row gives our value, the paper's, the cause and the author-question status:

    | Row | Ours | Paper | Cause | Author question |
    |---|---|---|---|---|
    | 2006 L | 50 px | ~100 µm (files: 60) | text and files conflict | provisional (D-155), on the sheet |
    | V-E5/E6 time | 48 h | unstated | provisional | — |
    | 2008 time origin | TST counter including 100 relaxation MCS, also reported as N + 100 | — | A-19 | on the sheet |
    | 2006 E₀ | 5000 | > 2000 (files: 2000 or 5000) | the files disagree (D-13) | on the sheet |
    | field scheme | unsplit explicit Euler | operator-split | differs by 0.11 % of max c per MCS | not an author question |
    | ΔH arithmetic | Float | integer-truncated | M9 | not an author question |
    | 2006 seeding | 10² squares | Eden | A-15 | on the sheet |
    | 01b Fig. 2 geometry | 1000 seeds on 85:417 of 502² | — | A-9 | on the sheet |
    | V-C3 low plateau | early 0.39–0.43 | 0.35 ± 0.07 | — | the FULL run decides |

## D-154 Paper scope: all 12 reference models, no fallback set; deviations as a table per model; no cross-framework speed comparison (2026-10-06, maintainer; relayed by the peer session "Potts.jl models and publications")

- **Scope.** The Potts.jl paper waits for all 12 reproductions on the PI's list (paper-model list, 2026-09-29). There is no minimum or fallback set. Steps 4–12 are planned to completion; steps 6–12 become items when step 5 merges, as already planned.
- **Deviations.**
  - Each model's docs page, and the paper supplement, carry a deviations table. It lists every failed or provisional target with four columns:
    - our value;
    - the paper's value;
    - the suspected cause;
    - the author-question status (not asked / asked on date / answered → D-entry).
  - The main text names only the deviations that matter. V-PRE5 (D-151) is the first row.
  - The reproduction acceptance's "deviations table" (ROADMAP Phase 6, `TUTORIAL_TEMPLATE.md`) takes this form. Pages frozen before this entry are brought into it under P6.0bd.
- **Speed.** The paper makes no throughput comparison against CompuCell3D, Morpheus or Artistoo; no item is filed. The OpenVT submission keeps its own time-to-10⁴ figure, as the consortium manuscript requires. P6.15g's profiling stays, for our own sweeps.

## D-155 Phase 6 gates: no author question blocks a model; gated models ship provisional (2026-10-06, maintainer: "Ship provisional now", relayed by the peer session "Potts.jl models and publications"; checked against model-specs README §4–§5)

- **Rule.** A ROADMAP gate never parks an item. Where an author question is open, the model ships now with a labelled default, and the default gets a row in the D-154 deviations table. An answer that arrives later becomes a D-entry and, if it changes a value, a re-run.
  - This supersedes the "block" and "ask first" wording of README §4.3 (B2, Bauer pixel size: provisional 0.55 µm/px) and §4.4 (J3, Jiang 2005 Rb → E2F: provisional inhibitory). The spec side is amended by the peer session.
- **Lifted as resolved.** C4 (Fortuna, P6.5d) was resolved on 2026-09-30 from the CC3D 3.7.9/3.6.2 source (README §4.11 C4, §5 item 2): F ≈ 1, with diffusion and decay before secretion. The Fortuna J_cyto–lam question (20 vs 10) is a non-gating sheet question.
- **Provisional defaults in force:**
  - F1 (foam): the displacement form, with γ₀ calibrated via γ₀/J ≈ 1.9.
  - Y1 (myxobacteria): the unit vector.
  - N1–N3 (Jafari/Andasari): a clamp, per-cell uptake, χ calibrated.
  - Merks 48 h and L 50/60 (D-153).
  - B2 and J3, as above.
- **Not an author question.** Y2 is our ruling: sequential first, then checkerboard validated statistically (README §4.10).
- **Questions.** Every model question goes on one sheet for the maintainer and Dr Jiang (`author-questions/PI_SHEET.md`, gitignored, kept by the peer session). Dr Jiang sends the letters, and nobody here contacts authors or the consortium. V-PRE5 (D-151) goes to Glazier.

## D-156 Paper-run policy, rendering, release uploads and scope (2026-10-06, maintainer; relayed by the peer session "Potts.jl models and publications")

- **Compute (amended the same day).** Offline FULL reproductions and sweeps may run on the maintainer's faster PC over Tailscale.
  - Runs are launched detached, with replicates spread across the PC's cores. Outputs are copied back to `lib/PottsModels/reproductions/data/NN/` on this Mac.
  - Commits, merges and pushes happen only on this Mac, through the coordinator. Nothing is committed from the PC (D-025).
  - Before a run, the PC is synced to the exact commit being reproduced, with `Pkg.instantiate()` if the Manifest changed. The provenance file records the producing machine: hostname, CPU, thread count, Julia version and commit.
  - Metal runs and the Metal gate stay on this Mac. The PC is CPU-only until a CUDA backend exists, and whether to scope that waits on its GPU being known.
  - Runs use the paper's n and lattice wherever the PC or this Mac makes that feasible. A cut is recorded as a D-154 deviation only when one is still needed.
  - **The machine (read over SSH, 2026-10-06).**
    - Host and OS: the maintainer's PC (reached over Tailscale), Ubuntu 24.04.
    - CPU and memory: AMD Ryzen AI Max+ 395 with 16 cores / 32 threads, 62 GB RAM and 360 GB free disk.
    - GPU: a Radeon 8060S iGPU (gfx1151) with ROCm 7.2.1. There is no NVIDIA GPU, so no CUDA item; an AMDGPU/ROCBackend item is not scoped.
    - Julia 1.12.6 at `~/.juliaup/bin/julia`; it is not on the non-interactive PATH.
  - **Where runs happen.**
    - FULL runs use a dedicated clone, `~/potts-full`, never the self-hosted Actions runner's workspace (`~/actions-runner/_work/…`).
    - The runner shares the machine, so a FULL run is capped below the full 32 threads, or the runner is paused, as the maintainer decides.
    - Runs are launched in detached tmux sessions (tmux 3.4, installed by the maintainer).
  - **In force** once the maintainer approved the clone (2026-10-06). Runs are capped at 24 threads; pausing the runner needs asking first.
- **Unstated parameters and rules** are calibrated to the paper's figures and labelled "calibrated": Bauer recruitment and degradation; Jiang 2005 T, α, θ, γ_P and lattice; Jafari Nivlouei hypoxia, necrosis, Wnt and division.
- **Rendering.** Cells are never drawn with outlines: no `boundaries = true` or `pottsboundaries` overlay in docs, paper-run videos or reproduction figures. `pottsplot` already defaults to `boundaries = false`. Existing uses are removed under P6.0bf.
- **Release uploads.** Any reproduction FULL-run video may go to the `reproductions-2026-10` release without asking each time (confirmed directly by the maintainer, 2026-10-06); this amends D-146's per-upload confirmation. Anything else still asks.
- **Publishing.** Each reproduction tutorial is published to the live docs when its model's FULL run is frozen.
- **Scope.**
  - The PI's deferred items 2 and 3 are closed: OpenVT is item 2, and Fortuna covers item 3, single-cell migration.
  - Fortuna is 14a, 14b (the polarization study P1–P6) and 14c.
  - FBCA reproduces 08a and calibrates 08b; ACRI 2018 is optional.
  - Cell sorting is Graner–Glazier only. The Osborne/Chaste rows V-OS1–V-OS5 are retired, not parked; the 09 page's row is updated under P6.0bd.
  - Zajac is a reconstruction with calibrated T and α (Z2). Thesis values are swapped in only if they arrive.
  - The extended library (Mombach, Shirinifard, Wang 2025, the hard-model set) comes after the paper.
  - The build order stays the ROADMAP order.
- **MTK.** The maintainer wants the paper to claim Potts.jl is ModelingToolkit-native as a whole ("Full MTK-native"). That conflicts with `research/mtk-native-investigation.md` §1, which found full nativeness unachievable now or within a year: the sweep has no equation form in MTK, and per-cell state is ragged and grows. Its recommendation (§7.1) is Catalyst-spatial nativeness, Level A. P6.0be scopes what the paper can defensibly claim and what work closes the gap. The maintainer decides the wording.
  - **Maintainer answer (2026-10-06).** Aim for the full claim. P6.0be designs toward full MTK-nativeness and reports what each step costs.
  - **Standing rule.** Development stops and the maintainer is asked whenever MTK causes major friction (blocked designs, workarounds that fight MTK's data model, large build-cost or latency increases), or a change would bring a major slowdown in runtime, construction time or the gate.
- **Per model.**
  - **Merks (into P6.3d/e).**
    - At a closed edge the ring rule matches TST (P6.0ae): out-of-domain sites count as a cell in `ring_cells`.
    - Digitise 01b Figs 5, 7–10, 12 and 13 and target them through the continuous-χ superset (M7), with inferred parameters flagged.
    - Plots show both clocks: relaxation-end time is the primary axis, with a note giving the code-MCS offset.
  - **Akeeb (P6.2d).**
    - V-A6 is un-parked with the area-equality classifier.
    - The FULL extras are run: the V-A7 full-sweep |r|, and V-A3–V-A5.
    - V-A8/A9 go on the PI sheet, since Dr Jiang is a co-author.
  - **V-PRE5 (P6.1g).**
    - One more bounded pass: ≥ 20 more replicates, and one scan per candidate cause.
    - If no candidate explains it, a fresh seed set is also tried.
    - After that it stays a reported deviation.

## D-157 Device testing and benchmarks are backend-neutral: Metal (Mac) and ROCm (PC), with ROCm in CI (2026-10-06, maintainer; coordinator design)

Amended by D-336: `POTTS_GPU` is the one device variable; `COREPOTTS_GPU` (and `LATTICEPDE_GPU`, `LATTICEFIELDS_GPU`) are gone, without aliases.
Amended by D-342 (2026-11-27): every lifecycle stage on Metal uses the paired 32-bit form; it stays unverified until a Mac is available.

- **Why.** The maintainer's PC (D-156) has a Radeon 8060S (gfx1151). A probe on 2026-10-06 with AMDGPU.jl, ROCm 7.2.1 and Julia 1.12.6 passed:
  - `AMDGPU.functional()`;
  - KernelAbstractions kernels in Float32 and Float64;
  - in-kernel `Atomix.@atomic` add and `@atomicreplace`.
  Library code already reaches devices only through KernelAbstractions. The coupling to Metal is in the tests and benchmarks: 23 frozen acceptance sites call `Main.Metal.MetalBackend()`, `test/gpu.jl` does `using Metal`, `GROUP=GPU` sets `POTTS_GPU=metal`, and `gate.jl` and `ab.jl` assume Metal.
- **Device harness (P6.0bg).**
  - One shared helper (`test/shared/devices.jl`) reads `POTTS_GPU ∈ {"", "metal", "rocm"}`, loads Metal.jl or AMDGPU.jl, and exposes `device_backend()`, `device_sync()`, `device_name()` and a uniform skip.
  - Every test project includes it. The frozen acceptance files are re-frozen to call it; the change is mechanical, and no assertion changes.
  - `GROUP=GPU` takes the backend from `POTTS_GPU`. AMDGPU joins the test projects as a dependency next to Metal; each loads only on its own platform.
- **What a device test may assert.**
  - Exact invariants, such as volumes equal to site counts and conserved quantities.
  - Same-seed determinism on that backend.
  - Statistical equivalence to the CPU (the D-029 pattern).
  - Never bitwise CPU–device equality, unless a test already pins it for an exact integer path.
- **Float64.** The rule "device code never touches Float64" stays for every backend, so code stays Metal-portable, even though ROCm has doubles.
- **CI (P6.0bh, approved by the maintainer).** A workflow job on the self-hosted runner (`runs-on: [self-hosted, linux, …]`) runs the GPU group under `POTTS_GPU=rocm` on pushes to `monorepo`.
  - Metal stays a manual merge check on the Mac, under `tools/exclusive.sh`.
  - FULL runs on the PC stay capped at 24 threads so CI keeps its share (D-156).
- **Benchmarks (P6.0bb, expanded).**
  - `benchmark/baseline.toml` is keyed by machine and backend, e.g. `mac.metal`, `mac.cpu`, `nucbox.rocm`, `nucbox.cpu`. Each machine checks only its own rows.
  - `gate.jl` and `ab.jl` take the backend as an argument.
  - By default `ab.jl` seeds the Tuple type cache equally on both sides, runs a same-commit control, and interleaves base and candidate. Today's P6.3b and P6.15c merges needed all three to read the Metal A/B: unseeded, it showed 5–6% artefacts that the seeded form measured at ≤ 1.010.
  - Benchmarks on the PC run inside a CI job or with the runner idle, never alongside CI tests.
- **Order.** P6.0bg, then P6.0bh, then the P6.0bb expansion, all before step 4, because every later model adds device code.
- **Compute location (maintainer, 2026-10-06).** No more intensive compute on the Mac. Every suite, benchmark, A/B, latency check, docs build and FULL run happens on the PC.
  - **Merge checks.** The coordinator commits the candidate merge locally, ships it to the PC as a git bundle, and runs the check script there over SSH. Feature branches stay local (CLAUDE.md), so Actions cannot gate a merge.
  - **GitHub Actions** on the runner re-runs the CPU and ROCm suites on every push to `monorepo`, as a safety net.
  - **Benchmarks** become paired interleaved A/Bs with a same-commit control, so a busy shared machine does not invalidate them. Absolute baselines are informational.
  - If the PC is unreachable, merges wait.
- **Metal verification is deferred** until all paper models are done, when the maintainer will have a Mac Studio: the Metal suites, the Metal gate rows and the Metal A/B. Until then, Metal-breaking code is caught on ROCm by a kernel-IR check (no `double` in any device kernel's LLVM IR; extends D-047) and by the static Float64 rule.
- **Core layout on the PC (16 cores / 32 threads; logical n and n+16 share physical core n).**
  - Benchmarks and timed checks own physical cores 12–15 (logical 12–15 and 28–31). A timed process is pinned to one logical CPU there, with its SMT sibling idle.
  - FULL runs and CI test jobs are pinned to `taskset -c 0-11,16-27`: 24 logical CPUs, the D-156 cap.
  - Measured 2026-10-06 under a load of 25 without pinning: an Akeeb sequential run read either ~40 or ~71 ns/site depending on SMT sharing, which made a same-commit control read 1.729.
- **Applied: P6.0bg (implementer ab17932a…5177eaf1; review: round 1 REQUEST CHANGES, round 2 APPROVE; merged 2026-10-07).**
  - **The harness.**
    - `test/shared/devices.jl` (module `PottsDevices`): `device_name`, `on_device`, `device_backend`, `device_sync`, `device_array`, `device_arraytype`, `device_package`. It loads Metal.jl or AMDGPU.jl only on request.
    - `test/shared/device_select.jl` (`PottsDeviceSelect.requested()`): POTTS_GPU, else COREPOTTS_GPU, with an error when they disagree. It is shared by the helper and the `GROUP=GPU` runner; when neither is set, the runner uses the platform's backend.
    - AMDGPU (compat "2"; 2.7.0 resolved on the PC) joins the test projects, with Metal and StableRNGs compat added.
    - Library code changed only in a comment: the `lifecycle_device.jl` compile-only path is correct on ROCm and is guarded by `test/device_ir.jl`.
  - **Re-freeze under this entry.** 15 frozen acceptance files, all mechanical: 26 `Main.Metal.MetalBackend()` sites become `device_backend()`, plus the `*_ON_DEVICE` predicates, `device_sync()`, and skip and title text.
    - No assertion, tolerance, seed or model changed. The reviewer read every hunk and recomputed all 77 sha256 values.
    - New Metal-only gates `P60V1_ON_METAL` and `P60V3_ON_METAL` cover only Metal.jl-internal instrumentation (wait counters, the Float64-refusal control).
    - p6_0n, p6_0r and p6_3b device testsets are newly wired into the GPU group.
  - **No-double guard** (stands in for Metal until P6.0bi).
    - A post-suite scan of every compiled kernel in AMDGPU's cache (`test/shared/device_ir_scan.jl`): optimized LLVM, with a cache-route negative control. 107 kernels in the CorePotts process and 372 in the Potts process, 0 containing `double`, including the P6.0ao `÷` fixture.
    - The hook-based controls and compile-only check stay in `test/device_ir.jl`.
    - A coverage check (`test/device_coverage.jl`): every CorePotts `gpu_*` and `*_body!` (39) must be scanned. 37 are; `propose_body!` and `commit_body!` are allowlisted because they are only inlined into scanned sweep kernels. A stale entry fails.
    - A new staged-lifecycle device testset (`FUSE_SITES = 0`, 13 checks against oracles) reaches nine previously unexercised stage kernels.
  - **Results on the PC (ROCm, gfx1151).**
    - `GROUP=GPU POTTS_GPU=rocm`: 35261 pass, 0 fail, 6 broken (the Metal-only skips).
    - CPU suites green.
    - PottsModels: counts identical to base, so no CPU test was lost.
    - `frozen.jl`: 231/231.
  - **Not yet verified on Metal (P6.0bi).**
    - The helper's Metal branch, the `device_package()`-based wait instrumentation and the staged-lifecycle testset.
    - Whether AMDGPU resolves on macOS in the shared Manifest.
  - **Open LOW (review note).** The coverage check enumerates CorePotts only. A future `@kernel` in Potts or an extension would be IR-scanned once launched, but its absence would go unnoticed; extend the enumeration if one is added.

## D-158 Recorded-value pins: our own code bitwise, upstream solvers to rtol 1e-12; CI resolves fresh (2026-10-07; coordinator, from the first P6.0bh CI run; under D-048, D-157)

- **Why.** CI run 37577518536 resolved the workspace fresh. It picked up newer OrdinaryDiffEqRosenbrock (2.7.4 → 2.7.5), LinearSolve, SciMLBase, ModelingToolkit and Symbolics patch releases than the agents' Manifests had.
  - Four rows of the frozen P6.0x "results unchanged (bitwise)" testset failed in the last bit, for example 1.4999999038193912 vs 1.4999999038193916.
  - All four were the `Adaptive(Rodas5P())` rows, which run upstream code.
  - Every ExplicitEuler and RK4 row, and every other bitwise pin in the suites, still matched.
- **Rule.**
  - **Our own code stays bitwise.** A value recorded from our own code (our steppers, kernels and generated functions) is pinned bitwise, because D-107 makes the generated term order canonical.
  - **Upstream numerics get a tolerance.** A value that passes through upstream numerical code (OrdinaryDiffEq integrators, LinearSolve factorizations) is pinned to `rtol = 1e-12`. That is still far below any modelling effect, and it does not break on an upstream patch release.
  - **Same-run comparisons stay bitwise.** Determinism checks that compare two runs inside one session are unaffected (the free determinism of the policy).
- **CI.** CI keeps resolving fresh, with no committed Manifest (the single gitignored Manifest stays). A future failure that is last-bit drift in an upstream-numerics pin gets the same treatment under this entry, not a chase.
- **Applied.** `acceptance/p6_0x_gather_ode_alloc.jl` was re-frozen under D-158. Its `Adaptive` rows now compare with `≈ rtol = 1e-12` and the other rows stay `==`.

## D-159 The paper's MTK claim: "built on ModelingToolkit", not "fully MTK-native" (2026-10-07, maintainer, on P6.0be; amends D-156's MTK aim)

- **Why.** P6.0be (`research/mtk-native-plan.md`) re-checked the three blockers against MTKB 1.77 / MTK 11.45 and probed each route.
  - Every route to a literal "fully MTK-native" claim trips the D-156 stop rule:
    - MTK-run fields are a major slowdown: an O(n²) dense mass matrix, about 62 GB at 256², superlinear even when patched, and no GPU path.
    - Per-cell state as MTK arrays is a major slowdown and friction, because fixed capacity forces a rebuild on growth.
    - The sweep as an MTK event, and the model as an MTK `System`, are major friction.
  - Upstream has no planned support for any of them.
- **Ruling (maintainer).**
  - **Wording.** Adopt the wording of plan §5: every Potts model is an MTK `AbstractSystem`; its ODE, initialization and event parts are compiled by MTK, and MTK models plug in as components; the stochastic lattice sweep is compiled by Potts.jl's own code generator (the Catalyst-style split).
  - **Do not claim** "fully MTK-native", "MTK simulates the CPM" or "models are MTK `System`s".
  - **Items.** P6.0bm, bp, bn and bo (in that order) and P6.0bs enter Phase 6, as an exception to D-134's Step 0 freeze. P6.0bq and P6.0bt are not adopted.
  - **Upstream.** Drafts are prepared locally (P6.0br), and the maintainer files them.
- **PC probes.** Heavy PC processes run under a memory cap (`systemd-run --user --scope -p MemoryMax=…`). The P6.0be probes were OOM-killed twice on 2026-10-07; CI was unaffected.

## D-160 P6.0bm: `hamiltonian(sys)`, `drives(sys)` and the `PottsSweepSpec` metadata payload (2026-10-07; coordinator, from the P6.0bm test author; implements D-159 / mtk-native-plan §6)

Amended by D-259 (item 4) and D-262: a `PottsSystem` refused MTK's metadata functions, so generic code read the payload from `Potts.inner(sys)`; the D-287 conformance batch later made the container forward them, so `hasmetadata(sys, PottsSweepSpec)` works again.

- **Why.** Plan §5 says a Potts model's Hamiltonian is a Symbolics expression "that ModelingToolkit's generic tools can inspect". Today the terms exist as `EnergyTerm`s but are reachable only through `getfield`, and generic code cannot tell that a system has a lattice sweep.
- **API (public, not exported).**
  1. **`Potts.hamiltonian(sys)`**, for `PottsSystem` and `CompiledPottsSystem`, returns an `AbstractVector` of `domain => expr` pairs.
     - There is one pair per `@energy` term, in declaration order. `@extend`/`extend` terms are merged, and component namespacing is applied as for the other accessors.
     - `domain` is the DSL domain value (`cells(k…)`, `clusters(k…)`, `contacts`, `contacts(r)`, `sites`, `edges(r)`).
     - `expr` is the energy density as written: a Symbolics expression over the declared parameters, variables and DSL built-ins.
     - Drives, constraints and the temperature are not terms.
     - H of a state is the sum of each term over its domain, with the conventions of `total_energy`.
  2. **`Potts.drives(sys)`** returns the `@drive copy => expr` expressions, in declaration order.
  3. **`Potts.PottsSweepSpec`** is a concrete type that serves as both the metadata key and the value type.
     - Documented properties: `hamiltonian`, `drives`, `constraints` (one entry per `@constraint`; the entry type is not public), `temperature` (as written) and `proposal` (default `VonNeumann(1)`).
     - `show` names the type.
  4. **Reading the payload.**
     - `ModelingToolkitBase.getmetadata(sys, PottsSweepSpec, default)` returns it, and `hasmetadata` is true, on every system built by `@potts_model` or the keyword constructor, on `complete(sys)`, on `mtkcompile(sys)` and its `.sys`, and after `extend`.
     - The payload always describes the system it is read from.
     - Whether it is stored or derived on read is the implementer's choice.
     - `setmetadata(sys, PottsSweepSpec, x)` throws an `ArgumentError`, since the payload is derived.
     - Other keys behave as in D-137 rule 2.
  5. **Not in codegen.** The payload never enters generated code or the fingerprint (D-137 rule 2), so code and fingerprint pins stay byte-identical.
  6. **Downstream detection.** Generic code tests `hasmetadata(sys, PottsSweepSpec)`. `ODEProblem`/`JumpProblem` on a Potts system remain `ArgumentError`s naming `PottsProblem` (D-137 rule 5).
- **Constraints accessor (coordinator ruling).** No `Potts.constraints`. MTK's exported `ModelingToolkitBase.constraints(sys)` already returns the Potts `Constraint` vector; it is documented as the accessor, and the constraints also appear in the payload.
- **Frozen acceptance.** `acceptance/p6_0bm_hamiltonian_metadata.jl` (freeze 0319469b, sha256 `a557377213a9f7b04bb879ad431be9357fa66b50c91afce82d320fdfc47b7367`).
  - On e47f0e28 (PC): 33 pass, 6 fail and 60 error, out of 99 tests.
  - Every error is an UndefVarError for `hamiltonian`, `drives` or `PottsSweepSpec`.
  - The controls and the D-137 guard pass.
  - A stub passes 249/249.
- **Gates.** The +5% warm-MCS gate, zero warm allocations, and the paired latency check (`benchmark/p6_0o_latency.jl`). Aqua ambiguities and piracy stay clean for the new `getmetadata`/`hasmetadata` methods. Stop and ask on major MTK friction or a major slowdown (D-156).

## D-161 Reproduction pages 01, 09 and 10 re-frozen after P6.0bf, P6.0bd and the page parts of P6.3f (2026-10-07; coordinator, from the p6-pages test author; two review rounds; under D-153, D-154, D-156)

- **Change (text, tables, plots and rendering only; no verdict changes).**
  - **09.**
    - The deviations table is in D-154's four-column form. V-PRE5 comes first, with values loaded from `data/09`.
    - The parked targets (V-PRE6, the V-PRE16 ⟨n⟩ part, V-PRE17) have rows, and V-PRE7–12, 14 and 15 are listed as not yet on the page.
    - V-OS1–V-OS5 are retired (D-156).
    - Timings are labelled with machine and backend.
    - The FULL video has no outlines and links to the new release.
  - **10.**
    - The four-column table gains rows for V-A6 (un-parking pending P6.2d), V-A8 and V-A9.
    - The timing is labelled and the videos have no outlines.
  - **01.**
    - The four-column table is seeded from D-153's review rows, plus the parked targets.
    - The wrong "Attempts per MCS" row is dropped, and Units is corrected (`nmobile` = TST's (sizex−2)(sizey−2)).
    - The plots use time after relaxation, with the code-MCS offset noted; every verdict still binds on the code counter.
    - The cell and field videos have no outlines; the field videos use a translucent cell fill.
  - **Public pages** cite "our open question list (README §5)", never the internal PI sheet.
  - The test files are unchanged.
- **New sha256:**
  - 09 `6dada30a62517729d879d4be777262466f8017b149118f9c678fd80d3a9134ed`
  - 10 `ce8742a1112dbe622e0c4b0698acc5b109b6b1aab0a2f76f000509146ec305b2`
  - 01 `c1f716ae1487779dc6fea97bd586fe9ac251e8010e18775c63fa0d60a41d72b7`
- **Video hosting (maintainer).** Releases on this repo are immutable once published.
  - The outline-free 09 FULL video is in the new pre-release `reproductions-2026-10-07`. It is byte-identical across two re-renders, and its trajectory equals the recorded `timeseries.tsv` at every save that is also a video frame.
  - The old outlined asset stays unlinked on `reproductions-2026-10`.
  - Each later batch of videos gets a new dated pre-release, created by the coordinator.
- **Also merged.** P6.0bf: the paper-run videos are re-rendered without outlines, and their sidecars record cpu, machine and hostname. Docs tutorials and manuals have no outlines.
- **Open.** P6.3f's FULL run, its 01b figure targets and video clock overlays remain open. P6.1h may reuse this re-freeze.

## D-162 P6.0bp re-scoped: no event callbacks today; `Potts.updates(sys)` now, MTK callbacks with P6.4c; the paper says "update rules" (2026-10-07, maintainer, on the P6.0bp test author's D-156 stop; amends D-159)

Amended by D-349 (2026-11-27): `@discrete_events` and `@terminate` (G1d) are off every model's critical path but stay in the plan.

- **Finding.**
  - Potts has no `@discrete_events` or `@terminate` yet (P6.4c), so `ModelingToolkitBase.discrete_events(sys)` and `continuous_events(sys)` already return `[]`.
  - Its event-like constructs run per cell, per site, per pair or per accepted copy: cell- and site-scope `@before_mcs`/`@after_mcs` blocks, `@on_copy`, `@divide … when`, `@link`/`@unlink`. Stored as `SymbolicDiscreteCallback`s, MTK tools would read per-entity rules as scalar unknowns, and so give wrong answers without any error (route B).
  - Timing also differs: `@after_mcs Every(5)` fires at t = 1, 6, 11, where an MTK period of 5 fires at 5, 10.
  - Only model-scope update blocks map faithfully, and no published model has one.
- **Ruling (maintainer).**
  1. **P6.0bp becomes `Potts.updates(sys)`** (public, not exported). It returns every update statement as written, with phase, scope, cadence and its `Equation` in MTK `Pre` form, on all four system forms. The compiled form reads the authored model (D-160).
  2. **Events as MTK callbacks go into P6.4c.** `@discrete_events` (model scope, `t`/`mcs` conditions) and `@terminate` are stored as `SymbolicDiscreteCallback`s from the start. Per-entity, per-copy and structural rules are never listed as callbacks.
  3. **Claim wording** (amends D-159 and plan §5). The paper says a model's *update rules* are Symbolics equations in ModelingToolkit's `Pre` form that MTK's generic tools can inspect. Its *events* are MTK `SymbolicDiscreteCallback`s only once P6.4c lands. Drop "compiled by MTK" for events: Potts compiles them.
- **Unchanged.** `PottsSweepSpec`; D-137 rule 5's refusals; the F7 rejection of MTK events inside components.

## D-163 P6.2d: the Akeeb FULL extras, the `akeeb_phenotype` classifier, and page 10 re-frozen (2026-10-07; coordinator, from the P6.2d implementer; two review rounds; under D-143, D-146, D-154, D-156, D-161)

- **Classifier.** New export `PottsModels.akeeb_phenotype(obs)`: the authors' area-equality classifier (`Implementation/TumorInvasionAnalysis/ResultExtraction.ipynb`, cell 3). It uses exact area equality and returns `:unclassified` otherwise.
  - Tested by hand cases and negative controls.
  - A data oracle rebuilds the authors' `phenotype_classification.csv` exactly from `invasion_metrics.csv`: 13,263 rows, 42 unclassified. The implementer ran it on the PC, and the reviewer reproduced it independently.
  - It skips with a named `@info` where the data are absent, as in CI.
  - It stays provisional until author question q1 is answered.
- **FULL record.** `reproductions/data/10/full-2026-10-07/` (commit 246427f1; PC, AMD Ryzen AI Max+ 395, CPU, 12 threads).
  - **Page at FULL:** 114 PASS, 2 FAIL, 3 PARKED, 1 reported. Every V-A3, V-A4 and V-A5 row passes.
  - **Sweep:** a separate 13,310-run sweep (seeds 2,000,000 + 100j + i, disjoint from the page's).
    - V-A6 reads 22.34 / 1.03 / 22.34 / 54.29 % against dataset A's 22.24 / 1.08 / 22.54 / 54.14 %: PASS under R3. R3's 5-point floor means the Single-cell row cannot fail; the page says so.
    - The full-sweep V-A7 gives every |r(PP, ·)| ≤ 0.027: PASS.
    - Both rules are verbatim from spec 10 §5.3, which predates the run.
  - **The two FAILs are one deviation, V-A2 P6** (invasive = infiltrative; no cell detaches there): 2642 vs 2155 ± 261, tolerance 447.
    - Attributed to sampling in the reference value: pooled over PP at (−2, 6), ours is 2487 against A's 2381 (n = 110 each; +4.5 %, z = 1.9). The sweep's own P6 runs are in band under R1.
    - The verdict stays FAIL, and no tolerance moved.
  - **Provenance.** The sweep's first session (PP 0.0–0.1) has a reconstructed provenance table; its per-level wall times are lost, and the record says so.
  - **Videos** were drawn with `boundaries = false` (D-156); the substitution is recorded. They are hosted in the pre-release `reproductions-2026-10-07-akeeb`.
- **Page 10 and its test re-frozen.**
  - **Page.**
    - V-A6 is un-parked: READY, with the classifier provisional.
    - The full-sweep V-A7 row is added.
    - Both are read as "FULL record" rows from `verdicts_sweep.tsv`.
    - The deviations table gains V-A2 P6, and the V-A8/V-A9 rows are updated.
    - The reported correlations and marginals appear as info, and the FULL banner links the record and the videos.
  - **Test.** It binds V-A6 (4 rows) and the full-sweep V-A7 (6 rows) to the committed `verdicts_sweep.tsv`, by reading the file only. The V-A6 `@test_skip` is removed; V-A8 and V-A9 stay skipped.
  - No pre-registered target, tolerance or seed changed.
  - **New sha256:** page `e12ccbba4e268985d2c191670bde462290b9d7d1db6435cb6d404c529723b46d`; test `cb514d8defdeff189e3540cb6148bed96837150c3bfafd4e4faef15a46a700e5`.
- **Open (P6.2e).** The FULL-record test checks the verdict strings, so a hand-edited TSV would still pass. Make it recompute V-A6's R3 and V-A7's |r| from the committed `sweep.tsv` instead.
- **Licence note.** The authors' data release has no licence file. Only derived statistics, and one derived heatmap panel in `10_akeeb_phenotypes.png`, are committed; no raw CSV. This was flagged to the maintainer.

## D-164 P6.0bp: `Potts.updates(sys)` (2026-10-07; coordinator, from the P6.0bp test author; implements D-162 ruling 1)

- **API (public, not exported).** `Potts.updates(sys)`, for `PottsSystem` and `CompiledPottsSystem`, returns an `AbstractVector`. There is one element per `@before_mcs`/`@after_mcs`/`@on_copy` statement, in declaration order across phases. Each element has these properties:
  - **`phase`:** `:before_mcs`, `:after_mcs` or `:on_copy`.
  - **`scope`:** `:cell`, `:site`, `:model` or `:edge`. It is the declared scope of the written variable; for `@on_copy x[target]`, the scope of `x`. A field-variable update reports `:site` (coordinator ruling).
  - **`every`:** `Potts.Every(n)`. It is `Every(1)` when no cadence is written, and always for `@on_copy`.
    - The statement runs after (or before) MCS m when `m % n == 0`, with MCS numbered from 0.
    - So `@after_mcs Every(5)` is seen at t = 1, 6, 11.
  - **`eq`:** a Symbolics `Equation` as written, in MTK `Pre` form.
    - The new value is on the left (at `target`/`new` for on-copy).
    - `Pre(x)` appears where it was written, and `x += e` becomes `x ~ Pre(x) + e`.
    - The symbols are the declared ones (as `complete(sys).x`).
- **Forms.** The result is the same on the plain, `complete` and `mtkcompile` forms. The compiled form reads the authored model (D-160): statements as written, before `@components` lowering. After `extend`, it lists the merged model's statements; the merge order is not pinned. The element type is the implementer's choice.
- **`Potts.Every`** becomes public (coordinator ruling), because it is the cadence value returned.
- **No codegen change.** The payload is not in generated code or the fingerprint, so code and fingerprints stay byte-identical (D-137 rule 2).
- **Events.** `discrete_events`/`continuous_events` stay `[]` until P6.4c, which re-freezes that check (D-162).
- **Gates.** The +5% warm-MCS gate, zero warm allocations, and the paired latency check.
- **Frozen acceptance.** `acceptance/p6_0bp_updates.jl` (sha256 `5847cfa4569c1e661e8a28354e1dcd8b40572dadfab2e6c59cb45f7a1f606dd0`).
  - On the tree without `updates` (PC): 133 pass, 4 fail and 23 error, out of 160. Every error is an UndefVarError for `updates`; the controls and the timing oracle pass.
  - A stub passes 261/261.
- **Follow-up (P6.0bv).** `mtkcompile` of an edge-scope `@after_mcs` fails with an opaque `KeyError: :edge`, a pre-existing gap. Support it, or refuse with a clear `ArgumentError`. Until then the test pins edge scope on the plain and completed forms only.


## D-165 P6.0bn: the model's own cell and model ODEs through `mtkcompile`; algebraic equations in `@equations`; `Potts.ode_system(csys, scope)` (2026-10-07; coordinator, from the P6.0bn test author; implements D-159 / mtk-native-plan §4 route A2, §6; amends D-038's wording)

- **Why.** D-159 adopted plan §5: "The continuous … parts of a model are ModelingToolkit systems compiled by `mtkcompile`." Today only `@components` systems take that path (`src/components.jl`). The model's own `@equations` cell and model ODEs are validated and lowered directly (`src/compile.jl`), and any non-differential equation is rejected ("equations are `D(x) ~ rhs`"). So MTK never sees them and has nothing to simplify.
- **What exists (measured on 4b81dd79, MTKB 1.77.0).**
  - No published model has a cell or model ODE. Merks has field PDEs only, and fields are not in this item (plan §3.3; P6.0bq).
  - An MTK `System` cannot be built from the authored equations directly. The DSL built-ins (`volume`, `id`) and gather and fold variables are plain symbols, so `System` throws "Variable `id` is not a function of independent variable t".
  - A per-scope template works. The scope's targets are the unknowns. Declared parameters become MTK parameters (`toparam`) under their own names. Every other leaf or opaque call becomes an input parameter: built-ins, other scopes' variables, `at` (cross-cell reads), `gather`, `population` and kind tests.
    - `mtkcompile` of this template eliminates explicit algebraic equations as observed.
    - After back-substitution, the rates of all-differential models are `isequal` to the authored ones. That held for P6.0x's gather, cross-cell and fold rates, so their code can stay byte-identical (p6_0o pins).
  - **MTKB alone vs full MTK.** With ModelingToolkitBase alone, `mtkcompile` moves `y ~ x` to `observed` but leaves `y` in the differential equations' right sides. It does not solve implicit equations (`0 ~ q + x − v` stays algebraic). With `ModelingToolkit` loaded, tearing substitutes the alias and solves linear implicit equations. Acceptance must not depend on which is loaded, so Potts accepts only explicit, acyclic definitions and checks this itself.
- **API (public, not exported).** `Potts.ode_system(csys::CompiledPottsSystem, scope::Symbol)`, where `scope` is `:cell` or `:model`.
  - It returns the `ModelingToolkitBase.System` that `mtkcompile` produced from that scope's `@equations`, or `nothing` when the scope has none.
  - The system is complete and scheduled (`isscheduled`, the mark of an `mtkcompile` result).
  - Its unknowns are the scope's differential variables, under their declared names. Each algebraic variable is an `observed` equation, not an unknown. Each declared parameter the equations read is a parameter under its declared name.
  - **Inputs.** Everything else the equations read is an input parameter whose name is not pinned: built-ins, other scopes' variables, gathers, folds and cross-cell reads. The equations' right sides may still name observed variables, as MTKB leaves them.
  - **Standalone use.** A template with no inputs is an ordinary MTK system, and `ODEProblem(ode_system(c, :cell), …)` solves it.
  - Any other scope is an `ArgumentError`. So is an uncompiled `PottsSystem` (the message names `mtkcompile`).
  - **Which equations.** The template holds the bound model's cell and model ODEs: the model's own `@equations`, merged by `extend`. Whether the ODEs of continuous `@components` are also listed is the implementer's choice; they are already `mtkcompile`d as their own systems (D-038). Coupling equations (`comp.p ~ expr`) are never algebraic equations.
- **DSL semantics: algebraic equations.**
  - **Form.** `@equations` accepts `y ~ expr` when `y` is a declared cell or model variable. MTK's `mtkcompile` eliminates `y` (observed).
  - **Storage and reads.** `y` is not a stored state: it is not in `unknowns(mtkcompile(sys).sys)`. Everywhere the model reads it bare (ODE rates, updates, energies, divisions, observed quantities, folds over cells), it reads as its definition on the current state, as MTK's observed semantics do.
  - **Inspection.** It is readable through SII (`sol[:y]`, `getu`).
  - **Indexed reads.** Reads at an index (`y[new]`, `y[3 − id]`) are either supported (the index applied to every variable of the definition) or an `ArgumentError` naming `y`. The implementer chooses; this is not pinned.
  - **Rejected at `mtkcompile` (`ArgumentError`).**
    - Implicit equations (left side not a declared variable): "algebraic".
    - Algebraic equations for site, field or edge variables: "algebraic" and the name.
    - A variable with both `D(y)` and `y ~ …`, two definitions of one variable, a self-reference, or a cycle: "algebraic" and the name.
    - A write to `y` by an update, an on-copy update or a division rule: "algebraic" and the name.
  - **Operating point.** A value for `y` in the operating point (or `remake` `u0`) is an `ArgumentError` naming `y`. Initial values of algebraic variables belong to P6.0bo.
  - **Same with full MTK.** None of this depends on whether `ModelingToolkit` is loaded.
- **Lowering and numerics.** Potts still lowers the simplified rates into its own `CellPhase`/`ModelPhase` (D-014, D-038; the batched kernel is unchanged).
  - All-differential models keep byte-identical code and fingerprints (D-137 rule 7, p6_0o pins). Their results are unchanged: the P6.0x pins stay bitwise, and this file's recorded values are checked at rtol 1e-12 (D-158).
  - A model with algebraic equations runs like its hand-substituted twin, at rtol 1e-12 (D-158: MTK's symbolic pass is upstream).
  - Gather numbering (D-107) is unchanged. Rates keep the authored statement order, not MTK's equation order.
- **Cost.**
  - Warm cost: about 0.5 ms per scope per `mtkcompile` (Mac M-series and PC).
  - Cold cost: the first MTK `System` and `mtkcompile` after `using Potts` cost ≈ 1.1 s (Mac) and 1.3 s (PC). That is more than plan §4's 0.2 s, because loading Potts invalidates MTKB's own precompiled `mtkcompile`.
  - Models without cell or model ODEs, which includes every published model, build no template and pay nothing.
  - The P6.0bn precompile workload adds a cell ODE with one algebraic equation to `_PrecompileModel` (or `@compile_workload`), so that the cold cost is absorbed. On the PC this brings the first `System`/`mtkcompile` to 0.011 s/0.012 s, at a cost of about +0.1 s (+2 %) on `using Potts` (5.05–5.21 s → 5.21–5.27 s). **The workload addition is a merge condition** (coordinator ruling).
- **Gates.** The +5 % warm-MCS gate and zero warm allocations, both unaffected for published models. The paired latency check (`benchmark/p6_0o_latency.jl`) stays within +5 % on the gate models. Time to first MCS of a cell-ODE fixture is reported, not gated. Stop and ask on major MTK friction or a major slowdown (D-156).
- **Paper wording (D-159, D-162).** True once this merges: "The continuous parts of a model, its cell- and model-scale ODEs, are ModelingToolkit systems compiled by `mtkcompile`; Potts.jl lowers the simplified equations into its batched kernels." Fields are not included. They stay Potts' `FieldStep`, unless P6.0bq adds `PDESystem` input, and even then they would not be compiled by MTK.
- **Frozen acceptance.** `acceptance/p6_0bn_ode_mtkcompile.jl` (freeze b42755dc, sha256 `fd942b5916fc8d06aa558c3b72385225ad1fa2be748fd925917884a93e8c657d`). Red on 4b81dd79 (PC): 17 pass, 9 fail, 46 error of 72. The errors are UndefVarError `ode_system` and the old "equations are `D(x) ~ rhs`" rejection; the controls and U pins pass. A stub passes 183/183..

## D-166 Reproduction 09: V-PRE7 (temperature regimes) on the page from a FULL record; page re-frozen; new page test (2026-10-07; coordinator, from the P6.1h implementer; two review rounds; under D-146, D-151, D-154, D-157, D-161)

- **Change.**
  - The 09 page reads V-PRE7's four verdicts from a committed FULL record, `data/09/vpre7-2026-10-07/`. The record has 10 paired replicates per T, for T ∈ {0, 2, 5, 10, 15, 20, 40, 80}, run on the PC (AMD Ryzen AI Max+ 395, CPU).
  - The reduced build adds a 64-cell smoke scan, as information only.
  - A new frozen test, `test/reproductions/09_cell_sorting.jl`, has three tiers:
    - **record:** shape, and the verdicts and four statistics recomputed from `timeseries.tsv` to 4 digits;
    - **smoke:** 64 cells, about 50 s, with controls;
    - **FULL:** T = 80 is `@test_broken`, a D-154 deviation rather than a relaxed tolerance.
  - The page's `annealed` helper no longer crashes when the highest-labelled cell has vanished. No earlier result changes.
  - The video is in the pre-release `reproductions-2026-10-07-vpre7`.
- **Result.**
  - T = 0 freezes (0.000): PASS.
  - The order at 10³ holds (0.349 > 0.191 > 0.135): PASS.
  - T = 40 stays above 0.07 (minimum 0.098): PASS, but with no plateau, a late monolayer, and a bar that T = 10 also clears.
  - **T = 80 fails:** 7.6 % of cells are gone at 500, against more than 50 %.
- **Deviation.** Not a port error.
  - The review checked bond counting, both neighbourhoods, Metropolis acceptance, the area term and the "gone" measure against the paper, and all match.
  - It is not a uniform temperature scale either: the contact scale matches at T = 2 and T = 10.
  - Our cells disappear too slowly, at both low and high T. This is consistent with an unstated convention for the area ΔH at a copy, or for a cell's last site. The evidence is one exploratory replicate (committed under `review_probe/`, not a verdict).
  - It is expected to affect V-PRE8 (λ = 0.1).
  - The question is on the PI sheet (B1, V-PRE7), status "not asked".
- **New sha256:** page `96f28a3388b9bab2f58184ca4cffb343eded8c7fd95fb328133baf69ca29cd91`; new test `626e4f8ab5387af352c6e0147d2cb7d737bc3541271208db2bbe12b5d5257551`.
- **Escalation.** This is a science question for the phase report (AUTONOMY §7.5).

## D-167 P6.2e and P6.0bx: two test-only re-freezes; CI runs `benchmark/test` (2026-10-07; coordinator, from the test author)

- **P6.2e (closes D-163's open item).** The page-10 FULL-record testset now recomputes its verdicts from the committed data instead of reading the PASS strings.
  - **V-A6:** R3 per phenotype, as in spec 10 §5.3.3 with its 5-point floor. It compares the counts in the committed `sweep.tsv` against dataset A's classified counts: 2950 / 143 / 2989 / 7181 of 13,263, with 42 unclassified. These are cited constants, checked against the record's paper column.
  - **V-A7:** the six |r(PP, metric)| < 0.05.
  - **Record checks:** the phenotype column is checked against `akeeb_phenotype`, and `verdicts_sweep.tsv` must agree with the recomputation to its printed precision.
  - **Negative controls:**
    - a one-run phenotype shift fails the agreement check;
    - an 800-run shift fails R3;
    - a PP-dependent invasive area fails V-A7;
    - a hand-edited verdict TSV was shown to fail.
  - The test header now lists V-A6 as READY (D-163).
  - No target, tolerance, seed or rule changed, and the test reads TSVs only.
  - New sha256: `d3ef12f4f06a5d9e56848aad1e272076d136540ffe495027d1a7da67f310d0f6`.
- **P6.0bx.** The P6.0s L1 privacy check (`benchmark/test/p6_0s_v7_tooling.jl`) now masks the sandbox's own `mktempdir` path before searching for `/tmp/`.
  - Why: on Linux, `mktempdir` lives under `/tmp`, so the literal check had always failed there, base 9efdf924 included.
  - The intent is kept, and two checks are added: the rewrite happened, and the real script fails the check (control).
  - On the PC the file passes 32/32 with the default TMPDIR and with TMPDIR under `$HOME`.
  - New sha256: `f05c55365955a5b11c65cc0e9756fd83c0d0461ffef0ab0c03c36a58023f926f`.
- **CI.** A new step runs `benchmark/test/*.jl` with `TMPDIR=$RUNNER_TEMP`. Until now CI never ran these tests, which is why the Linux failure went unnoticed.

## D-168 Reproduction 15, P6.15e: the F5 FULL record (100 runs of 1000 cells, case (b), and the γ = 10⁻⁴ control); V4 frozen (2026-10-07; coordinator, from the P6.15e test author and implementer; under D-146, D-148, D-154, D-157)

- **Frozen test.** `test/reproductions/15_openvt_f5.jl` pre-registers V4 as seven rows (V4.1–V4.7), with:
  - the pass bands and the peak rule;
  - seeds 15001–15100 and 15501–15520;
  - a closed 400² lattice with `edge_guard(5; terminate = true)`;
  - the γ = 10⁻⁴ negative control.
  
  It recomputes every verdict from the committed record, `data/15/f5-2026-10-07/`.
- **Re-freeze after the run.** The record falsified one premise of the first freeze (sha256 `92eee663…`): bin 0 of f also holds 26 cells with 0 < f < 0.01. V4.2 now drops exactly the f = 0 cells. No band, seed, run or verdict changes. Final sha256: `0f38ec2a495cd97e3da2ce1d70325db0e0651452d5838367003ab69d8ae14731`.
- **Result.** V4 fails for case (b) on three of seven rows. These are D-154 deviations, recorded in `deviations.tsv`; no tolerance was relaxed.
  - V4.1 (f = 0 fraction 0.888), V4.4 (a peak 0.865), V4.6 (mean a 0.849) and V4.7 (mean f 0.039) pass.
  - V4.2 fails: the nonzero-f peak is 0.425, against 0.25–0.35.
  - V4.3 fails: max f is 0.847, against ≤ 0.56.
  - V4.5 fails: min a is 0.066, from 30 crushed interior cells out of 10⁵.
  - The negative control fails V4.4 and V4.6, as pre-registered.
  - The cause probe rules out the division axis and connectivity for V4.2 and V4.3. A remaining candidate is that the pooled band mixes TST's and Morpheus's f definitions.
- **Not done here.** The consortium data (G) were not on disk, so there is no consortium overlay and the V4 constants were not re-checked against G. The user approved a scratch clone on the PC only (2026-10-07), `~/openvt/monolayergrowth` at 54f375f with no LFS objects; it is never in the monorepo. The O2 per-cell files are kept for the submission package (P6.15j).
- **Review round 1 (MERGE AFTER FIXES; no blocker).**
  - **Audit.** The V4 bands were audited from spec 15 only, not against G (D-147), so the cause wording stays provisional. Once G is available, the frozen rules are run on TST_5T, the only like-for-like f; Morpheus's f is length-scaled. This is recorded as information only.
  - **Expected failing set.** The record tier expects exactly {V4.2, V4.3, V4.5} to fail. The FULL rerun tier asserts every row with `@test`, so `REPRO=full` is red on those three by construction.
  - **Checks only some files.** The record tier checks only that `deviations.tsv` lists each failing row. It does not check the control rows or the "ours" column. Pinning both waits for the next re-freeze.
  - **First freeze not entered.** The first freeze (3dc6fbc4) was not entered in frozen.toml (AUTONOMY §7.2 step 2). The file was unchanged until the re-freeze, so there was no harm.
- **Review round 2 (consortium data; MERGE AFTER FIXES; fixed).**
  - **G audit.** The frozen V4 rules, run verbatim by `v4_on_g.jl` on G at 54f375f, pass all 7 rows for TST_5T and for Morpheus_5T. So the bands are right, and our three failures are real deviations.
    - Nonzero-f peak: TST 0.295, ours 0.425.
    - Max f: 0.553 against our 0.847.
    - Cells with a < 0.42: 0 against our 30.
  - **Causes re-ranked.** TST alone uses our pair-count f and σ_X = 0.4, and still reproduces the band. So the pooled-band mixing, the Morpheus f definition and Morpheus σ (C17/Q21) cannot explain the gap.
    - The leading candidate is TST's division on target area (C13/Q20).
    - A difference in TST's f pair loop is unverified and unlikely.
    - Q23 and Q24 are in spec 15 §7.
  - **G content in git.** On 2026-10-07 the user approved publishing the comparison: the fig5 TST row and a small table of G-derived statistics (README, `deviations.tsv`, spec Q23). Raw G files and histograms stay on the PC.
  - **Videos.** These are re-rendered with one categorical colour per cell (`CellIdentityEncoding`), at the user's preference, in `reproductions-2026-10-07-openvt-f5-cells`. That palette has a hashing bug that makes neighbouring ids share hues (P6.0by, D-172), so they are re-rendered again once it is fixed.
- **Videos.** These go in a new pre-release, `reproductions-2026-10-07-openvt-f5`: case (b) run 1 and control run 1, cells coloured by area, no outlines.

## D-169 P6.0bv: edge-scope MCS updates through `mtkcompile` (2026-10-07; coordinator, from the P6.0bv test author; follow-up of D-164)

- **Finding (405915dc).**
  - `@before_mcs`/`@after_mcs` statements that write an edge variable are accepted by `@potts_model` and listed by `Potts.updates` with scope `:edge` (D-164).
  - `mtkcompile` then fails with `KeyError: :edge`: `_schedule_block` (`src/schedule.jl`) orders stages by `:model`/`:cell`/`:site` only. `PottsProblem` compiles first, so no model with an edge update can run.
  - The update vocabulary also rejects `distance` in an edge update when the model is built.
  - No published model has an edge update.
- **Ruling: supported, not refused.** The meaning is already defined by the edge machinery: `_link_phases` loops over existing links and reads `_edge_env`. Support opens the remodelling family, from rest-length relaxation to bond ageing and FocalPointPlasticity-style adhesion maturation.
  - **When it runs.** An edge-scope MCS update runs once per existing link of the written variable's relationship. It runs after (or before) MCS m when `m % n == 0`, as D-164 sets out.
  - **What it reads.** It reads the environment of `edges(rel) => …` and `@unlink`: `a`, `b`, `distance` (the centroid distance), parameters, `mcs`, and its own relationship's edge variables. `Pre(x)` is the value at the start of the block.
  - **Both ends.** Both stored ends of a link get the same new value.
  - **No structural change.** No link is created or removed, and empty slots are untouched.
  - **Refusal.** An edge update reading another relationship's edge variable is an `ArgumentError` at `mtkcompile` naming the variable and its relationship (as `_check_edge_vars` does for edge terms and link rules).
  - **Not pinned.** How the stage is generated (host phase or kernel); stage order beyond the pinned values; reads of endpoint cell variables or of other updates' new values; `@on_copy` writes of edge variables.
- **Forms.** `Potts.updates(mtkcompile(sys))` equals the authored listing for edge updates, which extends D-164's F check to the compiled form. MTK's `discrete_events` stays empty.
- **Unchanged.** Generated code and fingerprints of models without edge updates, which includes every published model (D-137 rule 2). D-127's link payload initial values.
- **Gates.** The +5 % warm-MCS gate, zero warm allocations, and the paired latency check.
- **Frozen acceptance.** `acceptance/p6_0bv_edge_after_mcs.jl` (freeze d859bc10, sha256 `f2525d9f92aa3fc4886adde543a24a0b81733cc811676faeaf0b7d3dee23422e`).
  - Red on 405915dc (Mac): 24 pass, 1 fail, 2 error, 1 broken (device skip) of 28. The errors are the `KeyError: :edge` and the `distance` rejection; R gets a KeyError instead of an `ArgumentError`.
  - The 22 negative-control assertions pass.
- **Implementation notes (coordinator, after review round 1).**
  - **Kernel.** Edge updates run as a per-cell kernel (`CellPhase`), not a host phase: the CorePotts `HostPhase` with declared reads allocates on every call. The work item of cell `ea` handles each link with `eb > ea` and writes both ends, so each slot has exactly one writer.
  - **One stage per cadence.** All edge updates of one cadence run in one stage, after that cadence's non-edge updates.
  - **Reads of other edge variables in the same block.** These are allowed only as `Pre(y)`, and only when `y` is written at the same cadence. A bare read (the new value) or a cross-cadence `Pre(y)` is an `ArgumentError`, because edge variables are not in the snapshot machinery. This narrows "reads its own relationship's edge variables" for those two cases. An edge variable not written in the block reads its stored value.
  - **Several writers.** Writers of one edge variable at different cadences run in declaration order: the cadence stages are sorted topologically (D-042). Writers whose cadences would have to alternate, such as `rest` at Every(1) then Every(2) and `w` at Every(2) then Every(1), are an `ArgumentError` naming the variables and cadences. Cell scope has no such restriction because it orders by dependency levels; this one follows from the one-stage-per-cadence design.
  - **Draws.** `rand()`/`randn()` in an edge update are refused, because draws are not addressed per link.
  - **Review.** Three review rounds; the third returned MERGE.
  - **Links with a dead end.** A link with a dead end (volume 0, e.g. squeezed out by copies; lifecycle removals already drop links) is left untouched at both ends, as `link_delta` does (D-066), rather than given a NaN distance.
- **ROADMAP.** P6.0bv grows from Small to Small–Medium.

## D-170 P6.0bo: entity-local initialization through MTK's `InitializationProblem`; `@initialization_equations`; `Potts.initialization_system(csys, scope)` (2026-10-07; coordinator, from the P6.0bo test author; implements D-159 / mtk-native-plan §4 route A1, §6; supersedes D-165's operating-point refusal; amends D-075 §3.2 for entity-local equations)

- **Why.** D-159 adopted plan §5, under which a model's initialization parts are ModelingToolkit systems. Potts has no initialization equations today. Initial values are numbers or parameter expressions, and D-165 refuses operating-point values for algebraic variables ("belong to P6.0bo").
- **What exists (measured on 2bcc4b75, MTKB 1.77.0, Mac).**
  - MTKB's `InitializationProblem` works on a fixed-size per-cell template, with inputs as parameters. It handles explicit, implicit and nonlinear equations, guesses, `D(x) ~ 0`, and op values for observed variables.
  - MTKB has no default nonlinear solver, so Potts passes one; SimpleNonlinearSolve is already in the Manifest.
  - Parameters solved by initialization fail at `solve`, so the template uses unknowns with `D(v) ~ 0`.
  - Underdetermined least squares differs between MTKB alone and full MTK (x = 0.99 vs −0.0), so Potts is strict (`fully_determined = true`).
  - Warm cost is 2–3.5 µs per cell, at construction only.
- **API (public, not exported).** `Potts.initialization_system(csys::CompiledPottsSystem, scope)`, with scope `:cell` or `:model`.
  - It returns a complete `ModelingToolkitBase.System` whose `initialization_equations` are that scope's `@initialization_equations`, or `nothing` when the scope has none.
  - Its unknowns include the scope's variables the equations name, under their declared names, with no value when initialization solves for them. Declared parameters keep their names; declared guesses are the template's guesses. Other quantities are inputs, and their names are not pinned.
  - A template without inputs is solved by MTK's own `InitializationProblem`.
  - Any other scope, or an uncompiled `PottsSystem`, is an `ArgumentError`; the latter names `mtkcompile`.
  - It is separate from `ode_system` (D-165), which stays `nothing` for models without ODEs.
- **DSL semantics.**
  - **Form.** `@initialization_equations` holds equations `lhs ~ rhs`: explicit or implicit, linear or nonlinear.
  - **What they read.** A cell's own variables (bare), its built-ins, parameters, model variables, and `D(x)` of ODE variables (steady start).
  - **Guesses.** `r(cell), [guess = g]`.
  - **Scopes.** An equation that reads no cell quantity is model scope. Model scope is initialized before the cells, and cell templates read model values as inputs.
  - **Fixed and free variables.**
    - A written value (`= 0.0` included) or an op value is fixed.
    - A variable written with no value is solved for when its scope's equations name it; otherwise it starts at 0.0, as before. The macro records "no value written".
    - An op value `y => v` for an algebraic variable is the condition `y ~ v`, which supersedes D-165's refusal. Declared defaults of algebraic variables keep D-165's rule.
  - **Rejected (`ArgumentError`).**
    - Overdetermined: "overdetermined" and the variable.
    - Underdetermined: "underdetermined" and a free variable.
    - No solution: "initialization" and the variable.
    - Cross-entity reads (another cell, gathers, folds, site, field or edge variables): "initialization" and the name. They wait for P6.4a (R17), which re-freezes this.
- **Running.**
  - **When.** Once per `PottsProblem` construction and on `remake(prob; u0 = map)`, per cell on the host, before the first MCS. A saved state passed as `u0` keeps its values. Daughter cells are not initialized.
  - **Kernels.** Kernels, warm MCS cost and allocations are unchanged.
  - **Not pinned.** How the template is built; which solver runs; whether `remake(p = …)` re-initializes; `x => nothing`; `rand()`; one template per kind; which stage raises each rejection.
- **Unchanged.** Code and fingerprints of models without the section, which includes every published model (D-137, p6_0o pins). The F7 rejection of a component's `initialization_eqs` (p6_0k2).
- **Cost and merge condition.**
  - **Without a workload.** The first `InitializationProblem` after `using Potts` takes about 8.9 s, because Potts invalidates MTKB's compiled code.
  - **With a workload.** A `@compile_workload` building small initialization problems brings it to 0.07–0.14 s, with `using Potts` unchanged at about 4.8 s. **The workload addition is a merge condition**, as in D-165, so this is not a D-156 slowdown. The first nonlinear solve (0.3–0.6 s) should also be absorbed.
  - Models without the section pay nothing.
- **Gates.** The +5 % warm-MCS gate, zero warm allocations, and the paired latency check (`benchmark/p6_0o_latency.jl`).
- **Paper wording.** True once this merges: "Entity-local initialization equations are ModelingToolkit initialization systems, solved per cell by MTK's `InitializationProblem`."
- **Frozen acceptance.** `acceptance/p6_0bo_initialization.jl` (commit 68dd26a2, sha256 `bb0cf66ec0a433d52cc9f005d07fc354c0dfbda48a1eb32c921788679b1f57ca`).
  - Red on 2bcc4b75 (Mac): 10 pass, 11 fail, 42 error of 63.
  - The N controls pass.
- **Implementation notes (coordinator, after four review rounds; merge 2026-10-08).**
  - **Results are checked, never trusted.** Every result, in all three MTK problem shapes (explicit/observed, nonlinear, linear/SCC), is checked against its conditions.
    - **Residual.** The residual must be ≤ 1e-9 × the size of its terms, or the Newton correction must be ≤ 1e-9·max(|x|, floor) when terms vanish.
    - **Singular systems.** A scaled finite-difference Jacobian, whose step grows at most once to 1e-4·scale, refuses singular, dependent or flat systems ("does not determine `x` uniquely").
    - **No answer without a solution.** Systems with no solution, rank-deficient systems and least-squares answers are refused, so MTKB alone and full MTK decide alike.
  - **Solver.** Newton (SimpleNonlinearSolve) uses a relative tolerance of 1e-13 with restarts. Solver exceptions become ArgumentErrors naming initialization and the variables.
  - **Guesses.** Guesses may be symbolic and are evaluated with the parameter values.
  - **Kind tables.** Kind tables at the cell's own kind (`g[kind]`) are readable.
  - **Limits (documented).**
    - A root of multiplicity m is solved to about eps^(1/m). Multiple roots at exactly 0 are refused.
    - A kink closer than 1e-4·scale to the result is not seen.
    - Cancellation beyond Float64 (`v + 1e15 ~ 1e15 + volume`) is refused.
    - A 0.0 default guess fails for symmetric equations.
    - `remake(p = …)` neither re-initializes nor re-evaluates written defaults.
  - **Built-ins read.** Initialization reads only `volume`, `id` and `kind`.
  - **Cold cost** of the first problem, over the same model without the section: explicit equations +0.05 s; one nonlinear equation or a linear system +0.10–0.15 s; mixed coupled nonlinear with steady ODE starts +0.25–0.45 s (Mac). The remainder is SymbolicUtils' per-task cache, which no workload can cover. MTK's own `InitializationProblem` on the template takes about 0.6–1.2 s cold. `using Potts` costs +2 %.
- **ROADMAP.** P6.0bo stays Medium. The cold cost reads "≈ +9 s cold before the workload, ≈ 0.1 s after", not "+0.5 s".

## D-172 P6.0by: per-cell colours separate neighbouring ids (2026-10-07; coordinator, from the P6.0by test author and the P6.15e review; AUDIT A-80, A-87)

- **Gap.**
  - The automatic palette for `CellIdentityEncoding` mapped the key `(id << 32) ⊻ generation` to the hue frac(key·φ⁻¹). Since frac(2³²·φ⁻¹) ≈ 0.497, hues alternate between about 0.5 and about 1.0, drifting −0.005 per id.
  - Ids two apart look the same, and cells born together are neighbours. We never draw outlines, so colonies read as two colours.
  - From id 2²⁰ the Float64 product also loses hue resolution, and near id 4·10⁹ every cell gets one colour.
- **Rule.**
  - **Deterministic.** An automatic identity colour is a function of (id, generation) alone. It does not depend on the frame, the MCS, the site layout or the other cells present, and it does not use Julia's `hash`.
  - **Well mixed.** The key goes through a 64-bit integer mixer (splitmix64 or equivalent) before it is mapped to a colour. Ids at distance 1–8 are confusable (CIE Lab ΔE*76 < 10) for at most 12 % of pairs at every id range, and hues cover the circle.
  - **Generations.** A new generation of the same id gets a different colour.
  - **Cell types.** `CellTypeEncoding` colours for small type counts keep their golden-ratio spacing (types 1–8 pairwise ΔE ≥ 15).
  - **Unchanged.** A user-supplied `category_palette` is unchanged.
- **Consequences.**
  - Identity colours change from today's, so the OpenVT docs figures (`docs/models/openvt.jl`) and the F5 per-cell videos are regenerated, with no outlines.
  - No reference image or pin covers identity colours.
- **Frozen acceptance.** `lib/MakiePotts/test/acceptance/p6_0by_cell_colours.jl` (commit 43c495fc, sha256 `912671c407849f835eeb66f6fe1cf4f141bc0c3c34ad9d4bcbe63207b48933e5`).
  - **Checks.** It covers neighbour separation, identity-only dependence, generations, hue spread and cell-type distinctness. A local copy of the old formula is the negative control.
  - **Red on bba4d963:** 12 of 45 checks fail. A splitmix64 prototype passes 45/45.
  - **Wiring.** It is included from `lib/MakiePotts/test/runtests.jl`.

## D-171 P6.0bb: the paired A/B with two same-commit controls decides performance; `gate.jl` is the allocation check (2026-10-07; coordinator, from the P6.0bb implementer; three review rounds; under D-157, D-145, D-090)

- **Ruling.** "The +5 % gate" (D-160, D-164, D-165 and later) means `ab.jl <base> <cand> all cpu` on the PC, plus `rocm` when device code changes, with the defaults.
  - `dev` is the largest |ratio − 1| over every case and both same-commit controls; margin = 1.05 − dev.
  - **Exit codes.** Exit 0 (pass) when every candidate/base ≤ margin. Exit 1 when some candidate/base > 1.05. Exit 2 (unreadable) in between. Exit 3 for a disturbed run, which takes precedence over 1. Exit 4 for a harness error.
  - A noisy control cannot loosen the verdict. A control interval that excludes 1 is flagged on its case and enters the verdict only through `dev`.
  - `gate.jl` checks zero warm allocations, with informational timings; `--strict` restores the old 5 % rule.
- **`ab.jl` defaults.**
  - **Sides.** Base, candidate, `<base>-abctl` and `<cand>-abctl`, each in fresh processes under `exclusive.sh`, in an order rotating over 8 rounds.
  - **Seeding.** Each process is seeded to 500k Tuple-cache entries. With packages loaded the table already holds 222k–243k of 262 144 slots, so the earlier 8k seed did nothing.
  - **Environments.** Side environments are identical: `<side>/benchmark` with `<side>/test` stacked.
  - **Pinning.** Timed children are pinned to CPU 12 (sibling idle) under an 8 G cap; the parent pins itself to 0–11,16–27.
  - **Waiting and disturbances.** The harness waits for an idle runner and GPU inside the lock, under one deadline. It flags as disturbances a CI job other than its own ancestors, another GPU client, a busy SMT sibling, or another reserved CPU over 50 %.
  - **Statistic.** Paired (fastest for Metal), with a fixed-seed 95 % bootstrap interval.
  - **Control checkouts.** A control checkout must be a clean worktree at the top level of the same repository.
  - **Other modes.** `--inprocess` runs parameter and workload A/Bs.
- **ROCm timing.** AMDGPU's default `synchronize` read Graner–Glazier at 20, 47 or 2500 ns/site; its blocking form read about 43. The harness spins on `hipStreamQuery` (GC safepoint, yield, 120 s timeout), then `AMDGPU.synchronize(blocking = true)`, and reads 13.7.
- **D-090 contract narrowed.**
  - **L2.** The legacy `<case> <sequential|checkerboard> [rounds]` form with no options is kept for the frozen P6.0s test. The 3-argument default-metal form now errors, and `<case> metal` takes the paired form.
  - **T1 on ROCm.** It is the stream spin plus blocking synchronize above, not `KernelAbstractions.synchronize`. The generic `device_sync` still calls `KernelAbstractions.synchronize`.
- **Baselines.** `baseline.toml` is keyed `[machine.backend]`: mac rows (M1 Pro) and NucBox CPU and ROCm rows written at bbc39f07.
- **Measured 2026-10-07** (idle runner, 0 disturbed runs; base 9efdf924, candidate bbc39f07, which differs from the merged harness only in docs and baselines).
  - **Per-checkout offset.** Two checkouts of one commit differ by up to 0.0101 CPU (6/32 control intervals exclude 1) and 0.0226 ROCm (Merks 100², Wortel; 5/16). The offset survives pinning and seeding and sets the resolution: margins 1.0399 CPU and 1.0274 ROCm.
  - **Candidate vs base.** The candidate is a harness-only change. Candidate/base was CPU 0.9904–1.0043 and ROCm 0.9909–1.0173, so both pass under the ruling.
  - **Accept changed.** This replaces ROADMAP's ±1 % control accept. The Metal ±3 % accept moves to P6.0bi.
- **Open.** The cause of the per-checkout offset (P6.0bz) and library-side ROCm sync cost (P6.0bw).
- **AUTONOMY.** §7.3.2 and §7.4 are rewritten to match.

## D-173 Reproduction 15, P6.15f: F3 and F8 / V5 pre-registered (2026-10-08; coordinator, from the P6.15f test author; under D-146, D-147, D-154, D-157, D-168)

- **Frozen test.** `test/reproductions/15_openvt_f3_f8.jl` (commit 8c9b2c9a, sha256 `da7d145fbd71eb8722cf18312033df38cf21009b561fd310a45a55fb17f8b05d`).
  - **Targets.**
    - F3.1–F3.5 for cases (f) (σ_X = 0) and (b), against TST No_CI deterministic and stochastic. The F3 bands:
      - F3.1: |log₂ N − TST| ≤ 0.3.
      - F3.2: time to 1000 cells within ±5 %.
      - F3.3: r within ±10 %.
      - F3.4: A within ±20 %, both on t = 4.5:1:8.5 and at the end.
      - F3.5: deterministic synchrony at k = 0..3 must be ≥ 0.9.
    - V5.1 and V5.2 for cases (a) and (e) (β = 0.8). V5 was qualitative in the spec and is now numeric:
      - V5.1: the slope of mean log₂ N over t = 4.5:1:8.5 cycles is in [0.9, 1.1].
      - V5.2: max |mean log₂ N − t| over t = 0.5:1:8.5 is ≤ 1.0.
    - F8.1–F8.4. F8.3 (mean neighbour number) and F8.4 (g at 10⁴ cells) use bands from the CompuCell3D and Morpheus files in G.
  - **Negative controls.** The γ = 10⁻⁴ runs must fail F3.1, F3.2 and V5.1. Case (b) must fail F3.5's synchrony rule.
  - **Seeds:**

    | Case | Seeds |
    |---|---|
    | (f) | 15201–15300 |
    | (b) | 15001–15100 |
    | control | 15501–15520 |
    | (a) | 15701–15710 |
    | (e) | 15801–15810 |

  - **Lattices.** 400² to 1000 cells, and 1400² to 10⁴ cells.
  - **Cadence.** Saves every 39 MCS plus the stop, with `edge_guard(5; terminate = true)`.
- **G audit (D-147).** The test's own rules were run on G at 54f375f, on the PC. The resulting constants are frozen with their provenance, and an opt-in G tier (`OPENVT_MONOLAYER_REPO`) recomputes them (20/20). Spec 15 v3.2 records the audit.
  - TST deterministic is fully synchronous: N = 2^k from MCS 780·k, reaching 1024 cells at t = 10.01.
  - TST stochastic ends below 1000 cells in 98 of 100 runs, so t_stop is interpolated in log₂ N.
  - The TST `note.txt` gives T = 155 MCS. Fig 3 is still read in 775-MCS cycles (Q2 open).
  - The draft Fig 8a curves are legacy β = 0.8 runs (D4). Read in their own cycles they pass V5, as information only.
- **New public surface.** `PottsModels.openvt_frame(u; β, γ) -> (; x, y, i, n)` gives the O1 rows, where n is the number of distinct Moore(1) neighbour cells. It is checked against a brute-force oracle.
- **Checked before freezing.**
  - Red on e590f34e: the oracle and SMOKE O1 testsets error, and the record is missing.
  - A scratch stub passes every tier except the record.
  - A synthetic record exercises the record tier (874 pass, 5 deviations broken). Removing `deviations.tsv` turns those into failures.
- **Expected deviation risk (information).** Potts divides on actual area and TST on target area (C13/Q20, which also leads the F5 causes). So F3.2–F3.5 for case (f) may fail as D-154 deviations.
- **FULL compute.** About 3.3 core-hours, roughly 25 min on 12 threads on the PC.
- **Result (merge 2026-10-08).** The record is `data/15/f3-f8-2026-10-08/`: 240 runs, 9.2 core-hours. A first `:dynamic` launch was killed and none of its output kept. A post-freeze 12-run dry run is disclosed in the README.
  - **Pass.** Every pre-registered row passes, and every control fails as required. There are no deviations.
  - **Independent check.** The review recomputed all 22 verdicts in Python and confirmed the runner evaluates the frozen rules verbatim.
  - **Margins.** The closest margin is F3.4 for (f) at 0.143 of 0.20: our deterministic colony is up to 14 % larger than TST's.
  - **V1 warning (information, judged in P6.15g).** Uninhibited case (a) reaches 10⁴ cells at 15.17 cycles, against 13.57 ± 10 %, while case (e) matches TST at β = 0.8 (16.26 against 16.15). The gap opens between 10³ and 10⁴ cells, beyond the F3 and V5 windows. It is consistent with the F5 deviations and C13/Q20.
  - **Discrimination.** F8.1–F8.3 cannot fail, and V5 does not separate β = 0.8 from β = 0. The rows that discriminate are F3.5, the end values of (b), F3.2 and F8.4.
  - **Videos.** `reproductions-2026-10-08-openvt-f3f8`.

## D-175 Reproduction 15, P6.15h: F1 (Potts.jl panel and banner) and F4 (free-surface schematic) pre-registered; G1 equals the drawn count (2026-10-08; coordinator, from the P6.15h test author; under D-146, D-156, D-168, D-172, D-173)

- **Frozen test.** `test/reproductions/15_openvt_f1_f4.jl` (commit 2eb72e93, sha256 `a562c4497a638b9db1af290a653c5791275e0c6276d36521cf1598e3118bd9bb`). It is one light tier with no simulation.
- **F4 (M Fig 4, lattice panel; `G:results/free_surface.tex:31-110`).**
  - **Configuration.** A 7×7 closed crop, transcribed into the test: medium 13, cell i 12, i−1 7, i+1 9 and i+2 8 sites.
  - **Counts.** The .tex draws 13 magenta and 25 amber dashes, which equals the Moore(1) pair count, so f_i = 13/38. The commented-out 11/(11+29) caption is stale.
  - **Surface.** `PottsModels.openvt_f4_figure(σ, c) -> Makie.Figure`, public.
    - One Axis titled "Lattice models", with one `pottsplot` of σ: `CellIdentityEncoding`, medium RGB(236,236,236), `boundaries = false`.
    - One dash per pair of cell c, in data coordinates, across the shared edge or corner. Medium partners are RGB(231,41,138) and cell partners RGB(255,192,0).
    - A text shows both counts.
  - **No outlines.** The .tex's black cell outline and partial boundaries are not drawn (D-156). Only full-length lattice lines are allowed: a uniform site grid and the panel frame.
- **G1 unit test (spec §6).** The marks decoded from the figure must equal all of these:
  - the transcribed .tex dashes (the hand count);
  - a brute-force oracle;
  - `openvt_snapshot(u).f`, the F5 analysis path;
  - for all four cells, the ratio of medium to unlike pairs.
- **F1 (M Fig 1; `G:results/introduction.tex:50-92`).**
  - **Surface.** `PottsModels.openvt_f1_figure(frame; window = 64) -> Makie.Figure`, public.
    - The panel is one square Axis with one `pottsplot`: `CellIdentityEncoding` with the automatic palette (D-172), white medium, and no lines or stroked polygons.
    - It shows an unchanged window × window block centred on the colony rim, along the 45° diagonal from the centroid.
    - The banner is a `Makie.Box` of RGB(8,29,88), the Q18 proposal: panel-wide, 5/45 of the panel high and 1/45 above it, with a white bold `Makie.Label` "Potts.jl".
  - **Ruling (coordinator).** The panel is coloured per cell identity, not spec §4.0.2's "area blue→red with light-grey boundaries", following the user's preference for per-cell colours (2026-10-07) and D-156. It is listed as a stylistic deviation in the differences table, because other frameworks' panels colour by area (Q10).
  - **Window.** The 64-site default, about 8 cell diameters, is estimated from the TST closeup and stated as such.
  - **State.** The first state with N ≥ 10⁴ of case (a), run 1 (seed 15701, 1400², D-173 protocol), rendered on the PC by one FULL rerun. A composite with the consortium closeups is an opt-in `OPENVT_MONOLAYER_REPO` script, and no G image enters git.
- **Negative controls.**
  - Two perturbed configurations change both counts, and the snapshot's f, the decoded marks and the shown text all follow.
  - The outline detector catches `boundaries = true`, a `pottsboundaries!` overlay and boundary `lines!`.
- **Checked before freezing.** Red on b7379cd7: the figure testsets error, while the oracle and detector testsets pass. A scratch stub passes 120/120. CairoMakie and MakiePotts join the PottsModels test environment, and the functions live in a PottsModels Makie extension.

## D-176 P6.0bs: a frozen test of every MTK claim in the paper and docs, and of their wording (2026-10-08; coordinator, from the P6.0bs test author; implements D-159 and plan §5–§6; covers D-160, D-162, D-164, D-165, D-170)

- **Why.** D-159 settled the paper's claim as "built on ModelingToolkit", and D-162, D-165 and D-170 fixed its sentences. Plan §5 asks for a test that keeps the claim from drifting away from the code.
- **Frozen acceptance.** `acceptance/p6_0bs_mtk_claims.jl` (commit d6337cbb, sha256 `a7029706215ef4559ee098531bfcd12e312dd6b5a25d3356f9e1714f0487f856`). It has one testset per claim (C1–C9):
  - C1: every model is an `AbstractSystem`, not a `System`.
  - C2: generic accessors and SII work on models.
  - C3: `hamiltonian` and the `PottsSweepSpec` metadata.
  - C4: `ode_system` returns a scheduled system with algebraics as observed and not stored, checked against an Euler oracle.
  - C5: components: the alias is eliminated and a clocked recurrence runs.
  - C6: `updates` are in `Pre` form, and there are no MTK events.
  - C7: per cell, `initialization_system` equals MTK's own `InitializationProblem`.
  - C8: no field is in any MTK system.
  - C9: the sweep is Potts' own `mtkcompile`, and `ODEProblem`/`JumpProblem` are refused.
  
  It ends with a wording part (W) and its controls (N).
- **Wording (pinned).**
  - **Approved.** The docs (`docs/src`), and an in-repo paper source if one exists, contain eight sentences:
    - "Potts.jl is built on ModelingToolkit".
    - "Every Potts model is a ModelingToolkit `AbstractSystem`".
    - "…Hamiltonian are Symbolics expressions that ModelingToolkit's generic tools can inspect".
    - The D-165 sentence.
    - "ModelingToolkit models plug in as components".
    - "update rules are Symbolics equations in ModelingToolkit's `Pre` form".
    - The D-170 sentence.
    - "compiled from the symbolic Hamiltonian by Potts.jl's own code generator".
  - **Forbidden.** Ten patterns are banned wherever a reader sees text: `docs/` outside `docs/design/`, the READMEs, and the sources. They cover:
    - "fully MTK-native" and "MTK-native" as a whole;
    - events compiled by MTK, or events as callbacks or Symbolics parts;
    - fields compiled, solved or stepped by MTK, or written as `PDESystem`s;
    - MTK compiling or simulating the CPM;
    - models being MTK `System`s.
  - **Changes from plan §5.** "events" becomes "update rules" (D-162). Initialization uses the D-170 form, not "compiled by `mtkcompile`".
- **Red on 07757b51 (Mac).** 821 of 829 pass and 8 fail. Every code claim and control passes; the 8 failures are the approved sentences, which no docs page carries yet. A stub page passes 829/829, and an injected forbidden phrase is caught.
- **Implementation.** A docs page "Relation to ModelingToolkit" (docs/src, linked from the index and the API page) carries the eight sentences, each cited to its testset. No code changes.
- **Re-freeze triggers.**
  - P6.4c, when events become `SymbolicDiscreteCallback`s (C6 and the callbacks pattern).
  - P6.4a, cross-entity initialization.
  - Any new MTK claim.

## D-174 Reproduction 15, P6.15g: the F6 / T1 / F7 sweeps pre-registered; V1, V2, V2b, V3 and V3b frozen; G9 profile; FULL run parked for P6.4b1 (2026-10-08; coordinator, from the P6.15g test author; user ruling on cost; under D-146, D-147, D-154, D-157, D-168, D-173)

- **Frozen test.** `test/reproductions/15_openvt_sweeps.jl` (commit e17cafed, sha256 `877341215460d18ff89f24d0b685436035eef276c0da848b339178598253d961`).
- **Protocol.** A deterministic adaptive protocol that the record tier replays:
  - **Grid.** A grid with 10 / 5 / 1 replicates per point.
  - **Bisection.** Two steps on a 10⁻⁴ grid, for 8 targets: β at 1.1–20×, γ at 5–20×.
  - **Final points.** Both bracket ends are topped up to 6 replicates, except capped ends.
  - **Thresholds.** M's nearest rule, applied to point means.
  - **Cap.** The 20× cap is 210 335 MCS (t = Inf).
- **Lattices and seeds.** The β sweep runs on 1400² and the γ sweep on 1800². Seeds are 160 000 000 or 170 000 000 + 100q + k.
- **Rows.**

  | Row | Band |
  |---|---|
  | V1 | [12.213, 14.927] |
  | V2 at 1.1–20× | spread ± 0.02, or ± 0.005 from 5× |
  | V2b at 0.8727, 0.9, 0.9334, 0.95, 1.0 | ± 25 % |
  | V3 | "—" at 1.1× and 2×; spread ± 0.05 at 5–20× |
  | V3b | [61, 70] |
  | F7.1 | ≥ 0.90 |
- **Controls.**
  - NC1: γ = 0 must fail V3b.
  - NC2: V2b at a β offset of 0.05 must fail.
  - NC3: γ = 10⁻⁴ must fail V1.
- **G audit (spec v3.3).**
  - 13.57 is PhysiCell's γ = 0 value. The TST and Artistoo plateaus are 13.77 and 13.86.
  - G uses both forms of the threshold rule; Potts uses point means. Every G value under either form lies inside the bands.
  - The V2b abscissae are matched to Artistoo (0.8727, 0.9334).
  - Lattices are sized from the TST snapshots.
- **V1 risk.** V1 is frozen as stated, although D-173 measured 15.17 cycles for case (a). A V1 failure also makes the 1.1× β threshold "—". Both would be D-154 deviations. Relative thresholds based on t̄(β = 0) are reported alongside as information.
- **G9 profile (PC).**
  - The empty lattice costs 13.9–15.3 ns/site/MCS; each occupied site adds 40–90 ns.
  - Time to 10⁴ cells on 1400² is 428 s, or 486 s at β = 0.8, single-threaded.
  - The FULL run is about 160 runs and 11 M MCS·runs: about 125 core-hours, or 1.5–2 days on 12 PC threads. The empty-medium term is 60–80 % of the cost.
- **User ruling (2026-10-08).** Park the FULL run until boundary-site sampling lands (P6.4b1, D-177), which should roughly halve the cost. The design is unchanged.
- **Checked before freezing.** Red at b7379cd7 only on the record tier. Synthetic records exercise the pass, broken and fail paths.

## D-177 `BoundarySiteCPM`: a separate sweep algorithm that samples only boundary sites, statistically identical to `SequentialCPM` (2026-10-08; coordinator, user ruling; splits R10's boundary part out of P6.4b as P6.4b1)

- **User ruling.** BoundarySite is a separate algorithm from `SequentialCPM`, or at least an option. `SequentialCPM` is untouched: its code, fingerprints, results and gate stay as they are.
- **Design.**
  - **New algorithm.** `BoundarySiteCPM(; proposal = Moore(1))` is a new sweep algorithm next to `SequentialCPM` and `CheckerboardCPM`.
  - **Interior picks are null moves.** A site whose whole proposal neighbourhood has its own owner can only propose a copy of itself, which is a null move.
  - **Exact equivalence.** The algorithm draws only boundary sites. The run of interior picks skipped between two boundary picks is accounted exactly: it is geometric in the boundary fraction, with the same attempt count per MCS over all sites. So the sequence of non-null attempts has the same law as `SequentialCPM`'s, and MCS time means the same thing.
  - **Not bitwise.** The random stream differs, so results are equal in distribution, not bitwise (D-158 applies only to our own algorithm's determinism).
- **Scope.** P6.4b1 covers the boundary-set bookkeeping (incremental under copies, divisions and deaths), CPU first, and an option to select it wherever `SequentialCPM` is accepted. A GPU form, and the general `ProposalLaw` with Hastings acceptance, stay in P6.4b.
- **Acceptance (for the test author).**
  - **Equivalence.** Statistical equivalence with `SequentialCPM` on enumerable small systems: the exact stationary distribution, and transition statistics per MCS.
  - **Ensembles.** Matched ensemble statistics on published models, such as OpenVT growth curves.
  - **Speed.** Speed-up on mostly-medium lattices.
  - **Unchanged default.** Zero warm allocations, and an unchanged `SequentialCPM` gate.

## D-178 Reproduction 15, P6.15i: the "OpenVT monolayer benchmark" page test frozen (2026-10-08; coordinator, from the P6.15i test author; under D-146, D-154, D-156, D-161, D-168, D-172–D-175)

- **Frozen test.** `test/reproductions/15_openvt_page.jl` (commit c9a3b929, sha256 `8cbcb84a28bd213837e89aa10c8ed69f2bdcdc45c57cdf341fce3392f871d2a4`). It pins the Literate page `reproductions/15_openvt_monolayer.jl`. It runs no simulation.
- **Structure.**
  - One heading per item, in M's order: Fig 1–6, Table 1, Fig 7, Fig 8, Tables S1 and S5.
  - Each rendered section names its data directory, commit, machine and figure file.
- **Differences table (D-154).** It holds:
  - spec §1.1's C1–C17;
  - every recorded deviation, and every non-control FAIL (V4.2, V4.3, V4.5) marked FAIL;
  - the V1 row: 15.17 vs 13.57 cycles, 11–12 % slow beyond 10³ cells, dividing on actual area rather than target area (C13), never marked PASS;
  - the F1 per-cell colour row.
- **Media.**
  - The six release videos are linked from the current releases. Superseded releases are banned, and no video files are committed.
  - No cell outlines. `pottsplot` is used only with identity or type colours.
- **G-derived content.** Cited records need clean provenance, and only small figure and statistics files are allowed.
- **Banned.** The private sheet, `docs/references`, and any wording that implies contact.
- **Pending sweeps.** F6, T1 and F7 may read "pending: FULL run parked (D-174)" only while no P6.15g record is in `data/15/`. Once one merges, they must render from it, without a re-freeze.
- **Docs build.** The full docs build check is opt-in (`POTTS_DOCS_BUILD=true`).

**D-177 test frozen (2026-10-08).**
- **File.** `acceptance/p6_4b1_boundary_site.jl` (commit 41c14870, sha256 `3a7b524b099fc117c5dce316465555b9b4e57c4af5d04873eaf5114f1973eabf`).
- **Checks.**
  - **Exact law.** The 2×4 oracle with 6050 states: stationarity, and the laws at MCS 1 and 2, as χ² z-scores below 3.72.
  - **Time equivalence.** 60², Welch tests on means and variances.
  - **Boundary set.** It equals a from-scratch recompute.
  - **OpenVT growth.** SMOKE as an exact permutation test with p ≥ 1e-3; FULL as |z| ≤ 3.89.
  - **Allocations.** Zero warm allocations.
  - **Speed.** At least 1.5× on 400² at 5 % cover, asserted only when `POTTS_BENCH_PINNED=1`.
  - **Determinism.**
  - **SequentialCPM unchanged.** Two new bitwise records.
  - Every check is held to a false-failure probability of at most 1e-3, and each has a negative control.
- **Amendments.**
  - **Signature.** `BoundarySiteCPM(; acceptance = nothing, proposal = nothing)`, with SequentialCPM's defaults. `Moore(1)` above was only an example.
  - **Boundary set B.** It is exposed for tests as `CorePotts._boundary_sites(integ)`: linear indices, any order, no duplicates. Frozen and off-lattice neighbours do not make a site a boundary site.
  - **When B is rebuilt or updated.** On lifecycle events, `reinit!`, `u_modified!` / `refresh_frozen!`, and checkpoint restore.
  - **Attempts.** `stats.attempts` is still N per MCS, and a skip run never crosses an MCS end.
  - **Checkpoints.** Continuing from a checkpoint is equal in law, not bitwise.
  - **Backends.** A non-CPU backend is an `ArgumentError`.
  - **Gate.** Add a `boundary` row to gate.jl and ab_one.jl.

- **Amendment (2026-10-08, P6.15g).** Section (g) also allows `.csv` in a cited record (`P615I_RECORD_EXT`). The P6.15g sweeps record must hold the O3 `.csv` files and `f7/*.csv` under its own record tier. Re-frozen at commit c40d2725, sha256 `135c9c7f0b109c483dacae82c8c4ee7b625e63997181c12a83c2dbcf366e926a`. Nothing else changed. Sections (c) and (d) go green when the page renders the sweeps record.

## D-179 P6.0bw: the library's device waits go through `CorePotts._device_wait`, which spins without allocating on ROCm (2026-10-08; coordinator, from the P6.0bw test author; under D-157, D-158, D-171)

- **Measured (PC, ROCm, AMDGPU 2.8.0, CPU 12 under exclusive.sh).**
  - `step!` itself does not synchronize or transfer anything on the gate cases. The cost is at host read points.
  - Reading `integ.u` right after `step!` with the default wait:
    - the OpenVT lifecycle models: 12.9 ms median, about 110–170 MCS of GPU time;
    - Merks: 0.12 ms.
  - With a `hipStreamQuery` spin plus async device→host copies, every model reads in 0.12–0.19 ms.
  - AMDGPU's `copyto!` waits through its own default synchronize, so copies must also go through the helper.
- **Rule.** Library device waits (`_sync!` and device→host copies) go through `CorePotts._device_wait(backend; timeout)`.
  - **On ROCm.** A non-allocating `hipStreamQuery` spin (raw `ccall`; `HIP.isdone` allocates 16 B), then `hipStreamSynchronize`. `CorePotts._spin_until(done, timeout)` runs the spin: a GC safepoint, a `yield`, and a clear error on timeout.
  - **On CPU and Metal.** A plain synchronize.
- **Frozen test.** `acceptance/p6_0bw_rocm_wait.jl` (commit 7451d9f0, sha256 `7d464db54decea554bdfa11e5fb5a20b3e6a40ed1452a83836c955de074eca24`). It runs in the PottsModels suite and in the GPU group, with the include in `test/gpu.jl`.
  - **Helper.** The helper itself, yield and safepoint, and the timeout error.
  - **Hostcalls.** A hostcall kernel completes (`HostCallHolder`/`hostcall!`, because `@rocprintf` does not wait for the host).
  - **Results and allocations.** Results are bitwise unchanged on every gate case (D-158), with zero allocations on CPU and ROCm.
  - **Read points.** On ROCm, at most 6 of 300 reads take over 1 ms. On the current code it is 176–180.
- **Gate.** ab.jl's timed `step!` contains no library wait, so a ratio of about 1.00 is expected. The ROCm A/B is the merge gate.

**D-177 result (2026-10-08).**
- **Frozen test.** It passes at both tiers. SMOKE: 369 pass. FULL on the PC: 106 pass, every |z| ≤ 2.4.
- **Speed.**
  - 400² at 5 % cover: 4.40× (pinned).
  - OpenVT case (a), 1400² to 10⁴ cells: 2.83× (178 s against 504 s, one run each).
- **SequentialCPM.** Its D-171 A/B passes: worst candidate/base 1.010, against a margin of 1.032.
- **Review.** It found a stale skip constant: the constant was cached on |B| alone, so a mask change that moved N gave about 12.5 % too many picks. It is now cached on (|B|, N), with a regression test (335c8fec).
- **Shadow compare.** Its O(N) cost per MCS is documented: about 0.25 ms on 1400².

**D-174 amendment (2026-10-08, coordinator; the user's "wait for BoundarySite" ruling).**
- **Change.** The sweep algorithm is now `BoundarySiteCPM(; proposal = Moore(1))` (D-177) instead of `SequentialCPM(; proposal = Moore(1))`. Nothing else in the protocol, bands, seeds or controls changes.
- **Why this is legitimate.**
  - The two algorithms are equal in law (D-177's exact-law and time-equivalence tests).
  - The switch is made before any FULL run, so no data informed it.
- **Cost.** The FULL estimate drops from about 125 to about 45 core-hours (2.83× on case (a)).
- **Re-frozen file.** `test/reproductions/15_openvt_sweeps.jl`, sha256 `474c10c113705b09704faf945e4b8b1976693e4a5ee901a42dff963ff855de41`. The only changes are `P615G_ALG` and its protocol comment.

**D-179 result (2026-10-08).**
- **Frozen test.** It passes on CPU, Metal and ROCm, including the hostcall control on single-threaded Julia. (P) has at most 1 of 300 reads over 1 ms, against 176–180 before. Median reads are 111–199 µs.
- **Gate.** The ROCm A/B passes: 0.996 and 1.009 against a margin of 1.042.
- **Timeout.** It is 600 s by default (`CorePotts.DEVICE_WAIT_TIMEOUT`), the implementer's choice.
- **Review.** The stream is now drained before each device→host copy as well. An async copy into pageable memory may block inside HIP with no yield or timeout, which deadlocks a hostcall kernel on one thread.
- **Environment.** The ROCm code is an AMDGPU package extension of CorePotts. An existing local Manifest needs one `Pkg.resolve()` to pick it up; CI resolves fresh.

## D-180 Reproduction 15, P6.15j: the OpenVT submission package test frozen (2026-10-08; coordinator, from the P6.15j test author; under D-146, D-154, D-168, D-173–D-175, D-178)

- **Frozen test.** `test/reproductions/15_openvt_package.jl` (commit 1bb3ba3d, sha256 `0df9ec8774c72067a7a30a67997e8fef3d4a36f8897164420a7888a126edbb85`).
- **Generator.** `PottsModels.openvt_submission_package(outdir) -> outdir` builds `implementations/Potts.jl/` and `results/Potts.jl/` from the `data/15` records. The output directory must be outside git and empty; otherwise it raises `ArgumentError`.
- **Required files.** Each must equal the records:
  - the TST-style O4 relaxation CSVs (λ = 2 runs and the λ scan);
  - `table_S5.csv`, with its MSEs recomputed by the test;
  - per-run `measurements_s<seed>.csv` (`MCS,t,N,r,A,C,w,g`) for cases a, b, e and f, plus the replicate means the schema asks for;
  - `neighbors_<case>.csv`;
  - `closeup.png`, which is fig1.png;
  - the provenance without the hostname;
  - parameters, model sources, runners and READMEs.
- **Present or pending.** O1, O2, A3, O3 and O5 are either present and checked, or listed under "Pending". O3 and O5 (the D-174 sweeps) become required once a P6.15g record exists.
- **README.** It carries the D-154 deviations: C1–C17, V4.2/4.3/4.5 FAIL, and V1 (15.17 against 13.57, C13). It also states the per-cell colour choice (D-175) and the closed lattice.
- **Guards.**
  - An allowlist keeps G data and stray files out.
  - There is a scan for private and contact wording.
  - Two builds must be byte-identical.
- **Submission.** Submitting the package to the consortium stays the maintainer's call. Nothing is sent.

**D-180 amendment (2026-10-08, coordinator, from the P6.15j review).**
- **Bare closeup.** `closeup.png` is now the bare Potts.jl panel, `fig1_panel.png`, which is added (not named "closeup", which D-178 bans in record names) to the F1 record and rendered from its `window.tsv` without the banner. The consortium's closeups have no banner because the .tex adds one; the banner-carrying `fig1.png` would have shown it twice.
- **Re-frozen file.** `15_openvt_package.jl`, sha256 `3749800b464995fd8281aa362e92bc01996f2c86356471d520a610a5c71f018a`. Only the closeup line and its comment change.
- **Excluded scripts.** The package leaves out the record scripts that need a local consortium clone (`*_on_g.jl`, `compose_f1.jl`). They hold paths to G files, and they are of no use to the consortium.

**D-180 result (2026-10-08).**
- **Tests.** The generator passes the frozen package test (11/11). The page test and the F1/F4 test still pass.
- **Review fixes.**
  - Scripts that need a consortium clone are left out of the package.
  - Reruns are described as reproducible in distribution, not bit for bit.
  - The README's facts are read from the records, not hard-coded.
  - There is no duplicate V1 row.
- **Not adopted (both would need re-freezes; revisit if the consortium asks).**
  - O5 file names keep the frozen pattern `Potts.jl_gamma_<γ>_<MCS>MCS.csv`. β is 0 and stated in the README, rather than TST's `beta_<b>_gamma_<g>`.
  - The backend is a column of the README's records table, not a provenance field.
- **Licence.** The repository has no LICENSE. The package states none until the maintainer chooses one.

## D-181 Licence: MIT (2026-10-08; user)

- **Ruling.** Potts.jl and its `lib/` packages are MIT-licensed, the SciML and Julia norm.
- **Files.** A `LICENSE` file sits at the repository root, with a copy in every `lib/<pkg>/` so that each package can be registered on its own.
- **Copyright line.** "Praneeth Merugu and contributors".
- **Follow-up.** The OpenVT submission package (D-180) should state the licence in its README. That is a small change to the generator, checked against the frozen package test's README rules.

## D-182 P6.0bc closed: the D-145 kernel-cache symptom no longer occurs (2026-10-08; coordinator, from the P6.0bc test author's measurement)

- **Measured on 8938d07a.**
  - **Compilation.** A second `init`, `remake`+`init`, `remake`+`solve`, or an ensemble trajectory compiles no kernel. On OpenVT monolayer 48² the first init spends 983 ms (CPU) and 16.3 s (Metal) in the compiler; every later one spends 0 ms.
  - **Tuple-cache seeding in-process.** No timing effect (1.001 and 0.985).
  - **Metal A/B** (Mac, `openvt_monolayer_100`, 8 rounds, D-171 controls, base = candidate). Both modes pass, with exit 0:

    | Ratio | Seeded | Unseeded |
    |---|---|---|
    | candidate/base | 0.992 | 1.009 |

    The difference of 0.017 is inside the ±2 % accept. D-145 saw 1.07–1.115.
  - **Single-run spread.** 53 against 87 ns/site in both modes. That is the GPU's power state, not the type cache.
- **Ruling.** Nothing to build, so the item is closed.
- **Test not merged.** The drafted test (96525c71 on `feat/p6-0bc`) pins counters that would guard nothing today, so it is not merged. If the symptom returns, its fresh-process bitwise check and env-gated seeded/unseeded A/B are the starting point.

## D-183 Public pages do not name local reference files (2026-10-08; coordinator, before the first public deploy of the published models)

- **Problem.** The source notes of reproduction pages 01, 09 and 10 named local `docs/references/…` paths of the copyrighted PDFs and codebases we keep, which are gitignored and never committed. The published docs would have shown these. The P6.15i rule (D-178) already bans this on the OpenVT page.
- **Change.**
  - The PDF lines now read "Read in the version of record", keeping the DOI links.
  - The codebase and dataset path mentions are dropped.
- **Re-freeze.** Only these comment lines change. The three page files are re-frozen with their new sha256 in frozen.toml; their tests do not read these lines.
- **Rule.** Future public pages name sources by DOI or public URL, never by local path.

## D-184 P6.3f: reproduction 01's page shows the FULL record; the page test is re-frozen (2026-10-08; coordinator, from the P6.3f test author; under D-146, D-153–D-156, D-161, D-172, D-183)

- **Frozen test.** `test/reproductions/01_merks_page.jl` (commit 5307d504, sha256 `b8e101646de5b28909be70e75067580777c892ba130fc90d3cb45768640a2428`).
- **Page.** The page renders the FULL record `data/01/full-2026-10-08/` in one self-contained "FULL record (P6.3f)" chunk that runs no simulation. The test reads only files.
- **Provenance.** The item is P6.3f. The launch commit is clean and an ancestor of HEAD. The frozen 01 test's sha256 is `cc52d26c…`.
- **Jobs.** All 590 pre-registered jobs appear exactly once each, with their parameters, keyed by (row, seed, CI). The frozen test reuses seeds 7601–7910 across V-C7's CI and no-CI arms, hence the CI field in the key.
- **Snapshot oracle.** At least one 2006 job and one 2008 job have their observables recomputed bitwise, using the frozen test's own definitions.
- **Checks.**
  - 37 checks are recomputed from `replicates.tsv` by the frozen FULL rules. They must match exactly in `verdicts.tsv` and in the page's table.
  - V-C3's plateau check is split into its low and high halves.
  - `points.tsv` holds N and N+100.
- **Deviations.**
  - Every failing check gets a deviations row: FAIL, our value, the cause, and the question status.
  - D-161's rows, the provisional L 50/60 and 48 h rows, and the PARKED rows (V-E2–4, E7–9, C6, C8, C10, C11) are kept.
- **Videos.**
  - They are listed in `videos.toml`, with per-cell `CellIdentityEncoding` and `boundaries = false`, and their final state matches the record.
  - They are linked from a dated pre-release, `reproductions-2026-10-08-merks`.
  - There are no outlines and no `docs/references`.
- **Negative controls.** Perturbed plateau values, perturbed network values, a missing or duplicate seed, and an edited snapshot value.
- **Opt-in checks.** `P63F_SNAPSHOTS` (all snapshots) and `POTTS_DOCS_BUILD`.

**D-184 result (2026-10-08).**
- **The run.** The FULL record `data/01/full-2026-10-08` covers 590 jobs. It ran on the PC (CPU, 12 threads) in 3 h 37 min, about 39 thread-hours.
- **Verdicts.** 36 of 37 rows pass under the frozen D-153 rules.
  - V-C3's low plateau passes: 0.377 against 0.35 ± 0.07, so the at-risk row is gone.
  - **V-C12 fails.** The CI/no-CI displacement ratio is 1.26 against the band [1.5, 2.5]: 68.1 against 54.0 µm, where the paper has about 85 against 42. It is a deviation row. The displacement measure and time origin are unstated in the paper, and the frame bounds the sprout. It is on our open question list.
- **Page test.** It passes 365/365.
- **Videos.** They are on the pre-release `reproductions-2026-10-08-merks`.
- **Runner.** A sort bug in the observe step meant every job had to be rebuilt from its σ snapshots after the run. No data was lost.
- **Still open in P6.3f.** The 01b digitised figure targets (Figs 5, 7–10, 12, 13; 12 and 13 need new runs) and the video clock overlays.

## D-185 OpenVT consortium figures follow the other frameworks' style; paper-model pages are rewritten and merged into one section (2026-10-08; user rulings, confirmed in the coordinator session)

- **Consortium figures (amends D-156 and D-172 for these figures only).** This covers F1's Potts.jl panel and closeup, the F7 and F8 snapshots, and everything in the submission package (D-180).
  - **F1 colour.** Cells are coloured by area with `coolwarm`, scaled to the panel's own cell-area min–max, on the case (a) 10⁴-cell run.
    - The evidence: CC3D, TST and Artistoo closeups are coolwarm by area. Spearman(area, red−blue) is 0.995, 1.000 and 0.825 respectively.
    - The scale limits are our provisional reading of an open question. The differences table and D-175's F1 notes label them so.
  - **States.** Figures coloured by state show growing vs dormant from the per-cell `inhibited` flag, in the paper's colours (spec 15 §4.0.2).
  - **Outlines.** Thin black cell boundaries are drawn, as every framework panel draws them. They are pixel-edge boundaries between unlike ids, with no gaps.
  - **Everything else unchanged.** Docs videos, other models and the OpenVT docs videos keep per-cell colours and no outlines.
- **Page rewrite.** Each paper-model page reads in this order:
  1. a short intro;
  2. the `@potts_model` code that builds the model, with brief comments;
  3. a minimal run;
  4. results against the paper: the key figures, the paper-run video, a compact verdict summary and the four-column deviations table;
  5. a collapsed "Details" section: protocol, full verdict lists, the differences table and provenance.

  Verdict code is unchanged. Pages 01, 09, 10 and 15 are re-frozen for layout only.
- **One section.** "Models" and "Published models" merge into one "Paper models" section with one page per paper, the status page first.
  - Wortel Act stays as a model page marked "not a reproduction".
  - Old URLs keep working through stub pages that link to the new ones.

**D-175 / D-185 amendment (2026-10-08).**
- **Colour.** The F1 panel colours cells by full-state area on `coolwarm`, scaled to the panel's own cell-area min–max.
- **Outlines.** Thin black pixel-edge boundaries are drawn.
- **Scale limits.** These are a provisional reading of our open question list; the consortium does not state its closeups' limits.
- **Areas.** Full-state areas come from a deterministic rerun of case (a) run 1 (`window_cells.tsv`). It matched `window.tsv` site for site; 17 of the 41 window cells are cut by the window.
- **State colours** (from TST's 10k snapshots): growing RGB(44,123,182) and inhibited RGB(253,174,97).
- **F8.** It has no snapshot panels, so nothing to restyle.
- **Re-frozen tests.** `15_openvt_page.jl`, `15_openvt_f1_f4.jl` and `15_openvt_package.jl` (layout, prose and figure style only); pages 01, 09 and 10 also re-frozen for the D-185 layout.

## D-186 Reproduction 04 (foam, Jiang et al. 1999) is built in parallel streams (2026-10-08; user ruling "work on the foam model in full parallel"; plan in spec 04 §8)

- **Streams.** Only stream 5 waits on stream 1.
  1. **Engine.** P6.4a copy-scope `direction` (and `time`, `mcs`, `Metropolis(tie)` as ROADMAP lists them), through an engine test author and then an implementer. It is the one engine blocker: the shear form γ(y_i, t)·(x_i − x_j), minimum image in x, needs the copy direction.
  2. **Foam analysis functions** in PottsModels (spec 04 §2.8), tested on hand-built states: φ, neighbour lists and n, per-MCS T1 detection with a configurable counting unit (A-15), ρ(n), μ2(n), μ2(a), the Eq. 9 spectra, N̄ and the yield strain.
  3. **Frozen test.** The reproduction 04 test comes from spec §5.2 V1–V20. The A-1, A-2, A-8 and A-15 choices are pre-registered as calibrations (D-155, D-156).
  4. **No-shear page.** Brick wall → anneal → T = 0 relax → V1/V1b, plus coarsening.
  5. **Shear runs.** V2–V20 run as FULL on the PC once stream 1 lands.
- **Proposal law.** Until P6.4b's `UnlikeNeighbor` lands, the proposal is `BoundarySiteCPM` with a uniform neighbour. This is a labelled deviation; the targets avoid absolute MCS (A-5).
- **Not blockers.** P6.4c (events) and P6.4d (Tiling, T1 counts as library) are conveniences only.

## D-187 P6.4b2: foam analysis functions, test frozen (2026-10-08; coordinator, from the P6.4b2 test author; under D-186)

- **Frozen test.** `acceptance/p6_4b2_foam_analysis.jl` (commit 1457cc6c, sha256 `2820a76fa9462dbaa5475f3adace7d84b5e719fe654f9721303d64baff739044`).
- **Surface** (public in `PottsModels.Analysis`, spec 04 §2.8): `stored_energy` (Eq. 8), `side_counts`, `contact_changes`, `t1_events(prev, next; unit = :t1 | :pairs | :bubbles)`, `topology_distribution`, `central_moment`, `topology_moments`, `power_spectrum` (Eq. 9), `spectral_exponent`, `mean_t1` (N̄) and `yield_strain`.
- **Readings.** Spec questions go to the spec owner.
  - **Stored energy (φ).** Each unordered pair is counted once; the factor 2 cancels in φ/φ(0).
  - **Walls.** The closed y wall is not a side. With that reading the 256² brick wall gives μ2(n) = 7/16 = 0.4375, matching Fig. 11(c)'s 0.437, against 0.109 if the wall counted. This supports V1b.
  - **A-15 counting units.** One T1 counts 1 under `:t1`, 2 under `:pairs` and 4 under `:bubbles`.
  - **Periodogram.** |X|²/L, without the f = 0 bin.
  - **Yield.** The first T1 avalanche, as the paper defines it. Converting it to strain is the caller's job (A-9).
  - **μ2(a) unit.** It is a P6.4r calibration; areas stay in sites.

## D-188 P6.4a1: copy scope gains `direction`, test frozen (2026-10-08; coordinator, from the P6.4a1 test author; under D-186)

- **Frozen test.** `acceptance/p6_4a1_copy_direction.jl` (commit e4b85503, sha256 `ea3d4cada564a9939dac4589f2bc6e1a7c67f55cdfe6846cb85365f478e4c296`).
- **Surface.** The copy scope gains three entries, each computed from (source, target) alone:
  - `direction[k]`: x_target − x_source in `position` units. It uses the minimum image on periodic axes and the plain difference on closed axes.
  - `mcs`: n − 1 during MCS n.
  - `position[target|source][k]`.
- **Hexagonal lattices.** Either an `ArgumentError` that names `direction`, or correct values.
- **Algorithms.** Results match the hand-written reference bitwise on Sequential, Checkerboard and BoundarySite, on Float32 and on the device. Warm allocations are zero.
- **Foam shear.** The foam shear is a drive.
- **Deferred.** `Metropolis(tie)` is deferred: T = 1e-6 gives the A-6 T→0⁺ limit.
- **Not a blocker.** The shear can already be written today with px/py site variables, an `ifelse` minimum image and a model-level G set in `@before_mcs`. The test uses that form as its reference. So `direction` is a convenience, and P6.4r is not blocked on it.
- **Corrections.**
  - Spec 04 §8 says that `mcs` and `position` are available in drives. Both are rejected today.
  - The drive docs wrongly list `mcs`; the implementer fixes them.

## D-189 Connectivity vocabulary: a compositional connectivity layer and 12 maintainer rulings (2026-10-08; maintainer rulings relayed by the "models and publications" session; research doc `docs/design/research/connectivity-vocabulary.md`)

- **Design** (doc §8). Connectivity is expressed with these pieces:
  - the rule values `Local()`, `ArcOrPair()`, `Simple()` and `Global(; window)`;
  - one helper, `connectivity(kinds…; rule, penalty)`: the veto form in `@constraint`, the penalty form in `@drive`, and a build error on misuse. Merks' E₀ becomes `@drive connectivity(endothelial; rule = ArcOrPair(), penalty = E₀)`;
  - the composable Boolean `connected(c; rule)`;
  - the `shell` relation, the `pieces` fold and the `distinct` fold. `distinct` replaces `ring_cells`.
  
  Literature coverage (doc §5): of 33 connectivity forms, 9 are expressible exactly today, 6 approximately and 18 not at all. With this layer it is 20 / 11 / 2, and ruling 12 closes one of the two remaining gaps.
- **Rulings** (doc §13.1):
  1. **Names.** Mechanism names only. Provenance lives in the docs' mapping table.
  2. **One helper in two statements.** Misuse is a build error.
  3. **Gain test.** `Local(; gain)` checks the gaining cell, and it is **on by default**.
  4. **Adjacency.** `adjacency = :face | :full` on `Local()`, `Simple()`, `Global()` and `pieces`. The default is `:face`.
  5. **Closed edges (P6.0ae).** They count as a cell inside `ArcOrPair()` only. The raw folds keep "out of domain is nothing". Re-freeze `p6_0aa`'s edge testset.
  6. **Rename.** `components` → `pieces`, with **no alias**. `p6_3a` and every reference are renamed in the same change.
  7. **Out of domain in `Simple()`.** Out-of-domain sites are background.
  8. **Shells.** No custom shells in v1. Windows exist only inside `Global(; window)`.
  9. **`largest_piece`.** Comes with P6.9.
  10. **Full shell.** `Local()` refuses a full shell of the losing cell, as CC3D does.
  11. **CC3D claims.** Check the CC3D 4.3.1 source before claiming any behaviour is "exactly CC3D".
  12. **Euler tracker.** A cell-scope Euler-characteristic tracker is added now.
- **Consequences.** Rulings 3 and 10 change `Local()`'s dynamics wherever proposals reach past the face neighbours, or wherever a full shell is reachable.
  - **Akeeb.** It uses von Neumann proposals, so no change is expected. P6.3g confirms this with the frozen record test and an A/B.
  - **Re-freezes.** Pins of the legacy `MerksVasculogenesis` `rule = :local` and of full-shell acceptance are re-frozen through a test author.
  - **FULL records.** Any FULL record whose dynamics change is re-run on the PC and reported under D-154.
  - **Stop rule.** A major slowdown stops the work for a question to the maintainer (standing rule). The rule values are plain structs, so no MTK friction is expected.
- **Items.** P6.3g (surface), P6.3h (shell kernels), P6.3i (negative controls), P6.3j (Euler tracker) and P6.3k (CC3D source check). Also P6.0ae (ruled) and an amendment to P6.9. They are scheduled alongside the foam streams (D-186).

## D-190 P6.4r: reproduction 04 (foam, Jiang et al. 1999) test frozen (2026-10-08; coordinator, from the repro 04 test author; under D-186)

- **Frozen test.** `reproductions/04_foam.jl` (commit 27890d50, sha256 `b043d3e297ee13e8e718de8a48fb395f8bd5ec7cb5942bea7de36bcb9f1a784d`). Rows V1–V20 are pre-registered with the bands of spec 04 §5.2.
- **Tiers.**
  - V1 (interior hexagon share ≥ 0.95), V1b (μ2(n) ∈ [0.3, 0.6]), PREP and V19 run on SMOKE (2 foams) and FULL (10).
  - V2–V20 run on FULL with 5 replicates, plus the record tier.
- **Negative controls.** C-V1, C-V1b (counting the wall as a side gives 0.109; periodic y gives 0), C-V9, C-V12, C-V16 and C-V18, plus two in the SMOKE shear check.
- **Calibrations.** These are pre-registered and are not tuned against the results.
  - **A-1 (κ).** Set in two stages: a J = 3 grid fixes κ from γ₀/J ≈ 1.9, and the V5 scan then runs in paper units.
  - **A-2 (wall).** Closed y with no wall cells. The brick wall then gives μ2(n) = 7/16, the paper's 0.437.
  - **A-5 (time scale, new).** τ = 1/ū ≈ 3.45, because our MCS runs about 3.4× slower than the paper's with a uniform neighbour. Every shear time is in paper MCS. τ is listed as a deviation (DV1).
  - **A-8 (preparation).** Anneal at T = 3 for 10 MCS, then relax at T = 0 for 1000 MCS. Coarsen at Γ = 0 and T = 3 until μ2(n) reaches its target, then relax.
  - **A-14.** The two low-μ2(a) foams run on 320².
  - **A-15 (T1 counting).** `:t1`.
- **Shear gating (accepted).** The shear rows are gated on P6.4a1. Until it lands, the record tier is `@test_broken`; once it lands, the record tier fails until a FULL record exists. P6.4a1 is reviewed and merges first, so in practice the gate is open.
- **FULL cost.** About 4 ms per MCS on the Mac, so about 150 CPU-h, or 6–8 h on the PC. It runs on the PC (D-157) after the page implementation, outside benchmark windows.
- **Early signal.** V18 (< 0.5) reached 0.50–0.77 at β = 0.05 in reduced runs. A FAIL is reported under D-154, not tuned away.

## D-191 CC3D connectivity source check, P6.3k (2026-10-08; "models and publications" session, read-only source reading; `docs/design/research/cc3d-connectivity-source-check.md`)

- **`<Penalty>` by version.** The value is honoured in CC3D 4.3.1 and 4.6.0. From 4.7.0 on it is ignored, and a hard-coded 64 is returned. Akeeb's 2D XMLs therefore ran with ΔH += 1e5, which is a veto at T = 10. The audit's "soft 64" holds only for ≥ 4.7.0.
- **`changeEnergy` logic.** The logic is otherwise identical in every version read:
  - it returns 0 when the old cell is medium;
  - **rule 1 (gain):** the new cell, medium included, must own a face neighbour of the target;
  - **rule 2:** the old cell must form exactly one arc on the clockwise 8-ring;
  - in 3D the plugin throws.
- **Effect on Akeeb.** Under VonNeumann(1) proposals, rule 1 is vacuous and the full ring cannot be reached, so D-189 rulings 3 and 10 do not change Akeeb.
- **Source artefact.** Off-lattice ring positions are left at (0,0,0), so at a closed edge CC3D reads the owner of pixel (0,0,0). We do not reproduce this; we read off-lattice positions as nothing. Page 10 gets a deviations row (effect unmeasured), and the P6.3g mapping table lists it as a source artefact, not as a rule option. Whether to reproduce it is the maintainer's call; it is not reproduced unless the maintainer asks.
- **For P6.3g.** `Local(; gain = true)` tests exactly CC3D rule 1: face adjacency, with medium allowed as the new cell. The defaults of `Local()` then equal CC3D rules 1 and 2. In the mapping table:
  - CC3D 4.3.1–4.6.0 → `@drive connectivity(k; rule = Local(), penalty = P)`;
  - CC3D ≥ 4.7.0 → `penalty = 64`;
  - the hard form is the T → 0 limit.
- **Maintainer ruling, 2026-10-09 (relayed by the "models and publications" session): "no".**
  - We do not reproduce the (0,0,0) quirk.
  - P6.2f (merge 556ce1da) carries the page 10 deviations row and the sentence on penalty and version (CC3D ≥ 4.7.0 ignores `<Penalty>` and uses 64).
  - The page row does not name a CC3D version for the quirk, because the source reads the same in every version checked.

## D-192 P6.3j: the Euler-characteristic tracker design (2026-10-08; coordinator, from the P6.3j design note `docs/design/research/euler-tracker.md`; under D-189 ruling 12)

- **Design.** One `Int32` per cell for each adjacency that the model reads, wired like `surface`.
  - A copy changes only the losing and gaining cells.
  - Δχ comes from each cell's mask on the 8-, 6- or 26-site shell, using popcounts and bit masks; there is no lookup table.
  - `:full` reuses the `:face` formula on the complemented mask, with the sign flipped in 3D.
  - A model that never names `euler` gets no code.
  - A check script verified the local Δχ against full recounts in 2D, hex and 3D, on closed and periodic lattices, under both adjacencies.
- **Open questions.** I took the note's recommendation on each.
  1. **`holes = pieces − euler`** comes with P6.9, because it needs cell-scope `pieces`. v1 ships `euler(c; adjacency)` only.
  2. **A cell that wraps a torus** reports its true torus χ. For example, a wrapping band reads as one hole. This is documented.
  3. **3D in v1** ships `euler` only. Tunnels and cavities are derived later, once `pieces` exists.
  4. **`adjacency = :full` on hex** is accepted and equals `:face`, because hex has a single, self-dual adjacency. This is amended to match P6.3g (D-193); the first ruling here was a build error.
  5. **Tracking.** `euler` is tracked whenever the model reads it, whether in an energy or only as an observable.
  6. **Cluster-scope χ** is not in v1.
- **Accept criteria (P6.3j).**
  - Enumeration oracles: brute-force χ from flood fills of the cell and its complement, compared with the tracked value after random copy sequences. They cover 2D, hex and 3D, both adjacencies, and closed and periodic boundaries.
  - Negative controls.
  - An A/B showing zero cost when unused (D-171).
  - Zero warm allocations.
  - The device path works with no Float64.

## D-193 P6.3g: connectivity vocabulary test frozen (2026-10-08; coordinator, from the P6.3g test author; under D-189, D-191)

- **Frozen test.** `acceptance/p6_3g_connectivity_vocabulary.jl` (commit 37ffd8d5, sha256 `30f2c67e783ecf2d8c8c295550f6654e9a2c44312e7c6165b6590b5c91b2444b`). The P6.3i gain-side and hole controls are folded in, on Moore(1), NeighborOrder(2) and NeighborOrder(3).
- **What it covers.**
  - Rule values and options.
  - `components` is gone.
  - Enumeration oracles for the 7 rules, the folds, `connected` and the old-name values, on square, hex and cubic lattices, periodic and closed. The oracle agrees with CorePotts on 1764 states and with a global 2D oracle on 6000 of 6000.
  - Ruling 10 in 2D, hex and 3D.
  - D-191's CC3D rules 1 and 2 as the `Local()` defaults.
  - The ArcOrPair frame at a closed edge.
  - Build errors, each with a control.
  - The penalty form.
  - Byte-identical aliases.
  - Akeeb invariance.
- **Readings fixed by the test.**
  - A full shell means every position is in the domain and owned by `old`, so a full shell never occurs at a wall.
  - Under `:full`, gain means any shell site.
  - On hex, `:full` equals `:face`.
  - `connected(new)` under Local and ArcOrPair is not pinned.
  - The aliases are defined as: `ring_cells` ≡ `distinct(owner[n] for n in shell(target) if owner[n] != 0)`, and `ring_medium` ≡ `count(owner[n] == 0 for n in shell(target))`.
- **Re-freezes this forces.** These go through test authors, and the implementer lists the exact set.
  - The fingerprint pins of MerksVasculogenesis, AkeebInvasion and WortelAct: p6_0x, 0ag, 0ah, 0p, 0t, 0aq, 0ar, 0as, 0au, 0at, 0av, 0ax, 0aw, 0c2 and 0g.
  - p6_3a's Global testset (`components` → `pieces`).
  - p6_0aa's edge testset (P6.0ae).
  - p6_0m (e), where diagonal sources now hit the gain test.
  - Possibly p6_0v3 (the Merks digests) and p6_0bm.
  
  A fingerprint change with no change in dynamics is re-pinned. A change in dynamics on any FULL record is re-run on the PC and reported under D-154. Akeeb must show no change in dynamics (its frozen record test plus an A/B).

## D-194 P6.3j: Euler-tracker test frozen (2026-10-08; coordinator, from the P6.3j test author; under D-189 ruling 12, D-192)

- **Frozen test.** `acceptance/p6_3j_euler_tracker.jl` (commit 71260377, sha256 `0529f43e9676c8c3899945b63c766a3e1c09f278c58b2da72a143709efc09d5b`).
- **Surface.**
  - Cell scope: `euler` and `euler(; adjacency = :face | :full)`.
  - Copy scope: `euler[c]` and `euler(c; adjacency)`. The medium reads 0. A bare `euler` in a drive raises an ArgumentError.
  - Storage: Int32 columns `cell.euler` and `cell.euler_full`. On hex, `:full` equals `:face` (D-192 Q4, amended); whether it gets a column of its own is not pinned.
- **Pinned.**
  - Oracle recounts against flood fill, with 4 negative controls.
  - Tracked χ equals the oracle after every MCS, on Sequential, Checkerboard and BoundarySite, for models that read it in an energy and for observed-only models, and across divisions.
  - A torus band reads χ = 0.
  - ΔH equals the brute-force value in Float64 and Float32.
  - Build errors.
  - Six fingerprints of models that do not use `euler` stay unchanged (recorded on 2b128db5).
  - Zero warm allocations.
  - A device row.

## D-195 Privacy fixes (D-183): page 10 host name, sweeps record work path; and a ruling for P6.3g on structural parameters that shadow DSL names (2026-10-09; coordinator)

- **Page 10 leaked the PC's host name.** Its provenance lines printed `host <hostname>` on the published page, and the deploy scan missed it.
  - The host is removed from both lines of `reproductions/10_akeeb.jl`. Nothing else changes.
  - The page is re-frozen: sha256 `4e4a3fe8b6ffed9e853ab636f82090b2c2a8e37c7d5497bd2bf9aaa43223860d`, replacing D-163's.
  - The deploy scan now also rejects `nucbox`, and `praneeth` outside the repository URL.
- **The P6.15g sweeps record leaked a local path.** Its `provenance.toml` had a `work` key holding a local path.
  - The key is dropped from the record.
  - `openvt_submission_package` now drops `work` as well as `hostname`. This fixes `15_openvt_package.jl` (10).
  - The runner is left as it is, because its hash is pinned in the record. Future runners must not record local paths.
- **Ruling for P6.3g: structural parameters may shadow DSL names.** A structural parameter may shadow the new DSL names (`connected`, `shell`, `pieces`, `distinct`, `Local`, `ArcOrPair`, `Simple`) inside its model.
  - Example: WortelAct's existing `connected` structural parameter.
  - Renaming it instead would force about 12 more re-freezes, for no gain to users.
  - The docs page notes the shadowing.

## D-196 P6.3g re-freezes (2026-10-09; coordinator, from the P6.3g re-freeze test author, commit 6d2dfd03; under D-189, D-193, D-195)

- **Scope.** Twenty frozen acceptance files are re-frozen, for P6.3g alone.
- **Fingerprint-only changes.** The models' dynamics are unchanged. The check was a same-seed σ hash on Sequential and Checkerboard with Moore(1) proposals, 3 seeds each, matching base 2299d21d.
  - AkeebInvasion (both pins)
  - WortelAct with `connected`
  - p6_0g's `P60G_X_PIN`
- **Dynamics change.** The legacy `MerksVasculogenesis` (`rule = :local`) changes σ on every algorithm, because the gain test and the full-shell refusal now apply to Moore(1) copies (D-189 rulings 3 and 10). Its pins in these files are updated, each with a comment citing D-189 rulings 3 and 10:
  - p6_0ag, 0ah, 0aq, 0as, 0at, 0au, 0av, 0ax, 0c2, 0g, 0o (4 pins), 0p, 0t and 0x.
- **Fingerprint-only re-freezes:** p6_0ar and p6_0aw.
- **Behaviour changes.**
  - p6_0aa: the closed-edge frame is now refused (ruling 5, P6.0ae).
  - p6_0m (e): the oracle gains the gain test and full-ring refusal (D-191 rules 1 and 2).
  - p6_3a: `components(old; scope = Global())` becomes `!connected(old; rule = Global())` (ruling 6).
  - p6_3g: its alias testsets call through `Base.invokelatest`, to fix Julia 1.12 world age. Nothing else changes.
- **Unchanged.** Merks2006/2008 (reproduction 01), p6_0v3's Merks digests and p6_0bm. No FULL record uses the legacy `MerksVasculogenesis`, so no FULL re-run is needed under D-154.
- **Follow-up.** The default-build model-page video `paper_runs/merks_vasculogenesis` was rendered with the old rule. Re-render it once P6.3g lands (P6.3g-v).

## D-197 P6.9a: Global connectivity test frozen (2026-10-09; coordinator, from the P6.9a test author; under D-075, D-189, D-193)

- **Frozen test.** `acceptance/p6_9a_global_connectivity.jl` (commit 520302de, sha256 `704a7d54485bb0b97744e6c32b964f82e7822c6b6545adfb76d13ea0d10c3003`), 18 testset templates.
- **Readings.**
  1. Both cells use "does not increase the number of pieces". For `new`, this means the target x is adjacent to `new`.
  2. `window` applies to CheckerboardCPM only. SequentialCPM is exact: it ignores the window and its counter stays at 0.
  3. The window is an index-space box of radius W, using the minimum image.
  4. `stats.connectivity_deferred` counts copies that passed the acceptance draw but overflow the window. It is `nothing` when the model has no Global rule.
  5. A Global-refused copy with a non-finite ΔH fails the run.
  6. Cell-scope `pieces` and `largest_piece` take no window and are exact. Energies see exact after-values.
  7. Not pinned:
     - the penalty form with a window;
     - `window = nothing` on a device;
     - BoundarySiteCPM. It should behave like SequentialCPM, being equal in law; if not supported, it must give a build error that names it.
- **Test environment.** AllocCheck joins the PottsModels test environment.
- **Re-freezes forced at implementation.** p6_3a's "Global() is a reserved placeholder" check, and the error checks in p6_3g at lines 704–708. Both go through a test author.

## D-198 BoundarySiteCPM becomes a solver option, `skip_interior`; amends D-177 (2026-10-09; maintainer ruling relayed by the "models and publications" session: "i think we should completely clear out BoundarySiteCPM(). i like skip_interior as well". Consistent with the earlier instruction "make boundarysite a seperate algorithm than sequential, or atleast an option")

- **Why.** BoundarySiteCPM is an exact execution strategy: equal in distribution to SequentialCPM, with the skipped interior picks counted exactly. That makes it a solver choice, not model content.
  1. **Removed completely, with no alias.** `BoundarySiteCPM` comes out of exports, docs, algorithm tables and tests.
  2. **`SequentialCPM(; skip_interior = true)`** has the semantics BoundarySiteCPM has today:
     - it draws only sites that can propose a non-null copy;
     - it accounts exactly for the skipped picks;
     - the attempt count per MCS and the MCS time are unchanged.
     
     The default, `false`, compiles to today's SequentialCPM loop, and the gate is unchanged.
  3. **`CheckerboardCPM(; skip_interior = true)`** is the same option on the checkerboard. This is GE3 / P6.0bk, which folds in under this name: one concept, one keyword.
  4. **The skip composes with any proposal law.** For `UnlikeNeighbor` (P6.4b), the interior is "no unlike neighbour in the relation".
  5. **The planned `BoundarySite(rel)` proposal law is dropped** from P6.4b and api-synthesis §2.12. A boundary-only law with different time counting waits until a paper needs one; none of the 15 specs does.
- **Sequencing.**
  - The running foam FULL run (04_foam.jl `P64R_ALG`, D-190) is not touched.
  - After its record lands, the rename is one change (P6.0bk2): the 04 and 15 frozen tests, plus any others, are re-frozen with `BoundarySiteCPM()` → `SequentialCPM(; skip_interior = true)`.
  - **Code-identity check.** The rename must be code-identical: same RNG draws, the same σ on the SMOKE tiers, and the same verdicts. Equivalence in law was already shown under D-177, so no re-runs are expected.
- **Existing records stay valid.** Their provenance names BoundarySiteCPM as a historical fact. Each record README gains one line saying it is now `SequentialCPM(; skip_interior = true)`.

## D-199 Ergonomics items (2026-10-09; maintainer asked "how ergonomic is our library so far" and approved filing the assessment's list; relayed by the "models and publications" session; checked by the coordinator)

- **Assessment.** The library is very good for Julia/SciML users and good for CC3D/Morpheus modellers. It is only fair for biologists new to coding, and the items target that group. The assessment comes from rereading the docs, not from a user study.
- **Checked against the repository.**
  - `capacity = 256` in the OpenVT minimal run: confirmed.
  - "About a minute" for a first run, and "3200 of our MCS are 200 of the paper's": both confirmed in getting_started.
  - `pottsplot` takes a frame only: confirmed.
  - `attempts` (P6.4b) and `@terminate` (P6.4c) were already planned.
  - Two corrections to the proposal:
    - `count_contacts` is symbolic-only (`src/contact_folds.jl`), so E8 needs an `@observed` or a new helper for use after a run.
    - `coming_from.md` already maps the CC3D Connectivity plugin, so E9 adds the D-191 version note and the patterns still missing.
- **Items.** Filed as ROADMAP P6.E1–P6.E10.
- **Constraints.** API additions keep the old forms. None changes a frozen verdict unless the maintainer rules otherwise.

## D-200 Findings from the proposal-law research: paper over code (2026-10-09; maintainer approved the spec owner's list, relayed by the "models and publications" session; `docs/design/research/proposal-law-clues.md`)

- **Standing rule (maintainer).** "We trust the paper over codebases, but use both for research. If the OpenVT manuscript is accurate, choose it over TST."
- **Proposal law ruled out.** The proposal law does not explain V-C12, V-PRE5/7 or OpenVT V1/V3b/V4.x. The proposal laws of all four OpenVT frameworks are equivalent per MCS to ours. There is no sensitivity study on the proposal law.

1. **Merks V-C12: reference time.**
   - Fig 6E measures displacement from MCS 0, before relaxation. We measure from MCS 100.
   - The check runs on the PC from the stored FULL snapshots, with no new dynamics.
   - If the ratio moves toward [1.5, 2.5], V-C12's frozen definition changes to the paper's axis (MCS 0 → ≈ 19,800), through a test author, and the row is re-judged.
2. **Merks attempts per MCS (coordinator's call).** The paper says N = 200² = 40 000 attempts. We follow TST's 198² mobile sites, a 2 % difference in time scale.
   - **Now:** a deviation row on page 01. It states the 2 % time scale and that the paper wins.
   - **Next 01 FULL re-run:** use the paper's N through `attempts` (P6.E2, fractional attempts) once that lands. A FULL re-run is not worth it for this alone.
3. **Sorting V-PRE4 wording.** The paper's total is twice-counted Moore bonds, on boundaries about 10 % smoother after its T = 0 anneal (Moore counted twice ≈ 74k against 66.85k). This is not "not simply double counting".
4. **Sorting V-PRE5 suspected cause.** "Stochastic late coalescence; paper n = 1; light:dark share unstated". Sources: Durand 2021, Holm et al. 1991 and Franke 2022. The row reports "k of 22 replicates reach ≥ 0.90 single-cluster share at 10⁴" from existing data.
5. **OpenVT V1, V3b and V4.x suspected cause.** Where we differ from TST: "TST departs from the manuscript: divides on target area". `openvt_reference.jl` follows the manuscript.
   - The page notes that CC3D, Morpheus and Artistoo each depart from Table S1 in places.
   - Q23 on our open question list: the released TST stops at max_cell_count = 1000, so which build produced its curves beyond 10³?

- **Later, not now.** Durand & Guesnet 2016's connectivity-preserving CPM is probably expressible with `connectivity(…; rule = Global())`. It is an extended-library candidate after the paper.
- **Result for item 1 (2026-10-09).** Measured from MCS 0 → 19 300, V-C12 = 2.017 (bootstrap 95 % 1.91–2.13). CI is 82.8 ± 6.8 µm against the paper's 85; no-CI is 41.1 ± 1.8 µm against 42. The MCS-100 control reproduces 1.2605.
  - The frozen definition now starts at MCS 0. The band is unchanged.
  - The record gains `vc12_mcs0.tsv`, computed from the stored snapshots with no new dynamics.
  - The page test now requires the attempts-per-MCS deviation row (item 2).
  - Reproduction 01 is now 37 of 37.
  - Re-frozen: `reproductions/01_merks.jl` cf9a6b8b, `reproductions/01_merks_page.jl` fe3be096, and page `01_merks.jl` c11c5b92.

## D-201 Shell-based quantities reject a periodic axis of length 1 (2026-10-09; coordinator, from the P6.3j and P6.9a reviews)

- **The problem.** On a periodic axis of length 1, the shell's ±1 offsets wrap back onto the target site. Local and Global connectivity then count the target as its own neighbour, which lets copies through that split a cell. The same wrap gives wrong values for `pieces`, `largest_piece` and `euler`.
  - The P6.9a review found a concrete case: on 5×5×1 with a periodic third axis, a copy that splits a cell passes the local test.
- **The rule.** Building a problem raises an ArgumentError on the host when both of these hold:
  - the model reads any shell-based quantity: Local, ArcOrPair, Simple, Global, `connected`, `pieces`, `largest_piece`, `local_components`, `ring_*` or `euler`;
  - the lattice has a periodic axis of length 1.
  
  The message names the quantity and the axis, and suggests a 2D lattice or a Closed axis. There is one check, shared by all of these; it generalises P6.3j's check for `euler`.
- **Axes of length 2.** These are sound: random copy runs show no drift, and the lattice's offset-alias check already guards them.

## D-202 P6.3f: digitised targets from Merks 2008 (01b), test frozen (2026-10-09; coordinator, from the P6.3f 01b test author; under D-153–D-156, D-200)

- **Frozen files.**
  - The test: `reproductions/01_merks_01b.jl` (commit 72c7fc01, sha256 `62b60427…`).
  - Digitised data: `reproductions/data/01b/fig{05,07,08,09,10,12,13}.tsv`, plus a provenance README covering figure, page, method and uncertainty. All frozen.
  - The rows live in a new file because the page test pins `01_merks.jl` to the D-200 amendment.
- **Point rows.** 133 points across 13 curves. A curve passes when at most max(1, ⌊0.1n⌋) points fall outside paper ± band. The band is the wider of the paper's SD and our digitisation error.
- **Shape rows.**
  - F5.mid, F7.gap and F7.rise.
  - F8.dropCI and F8.dropNoCI.
  - F9.mid and F10.size.
  - F12.order and F12.rate.
  - F13: sign and order, with each arm's Σ ΔH within a factor √10 of the paper's.
- **Negative controls.** Seven, each of which must fail.
- **Inferred parameters (provisional under D-154; each becomes a deviations row).**
  - I1: the Fig 12 and 13 start is 256 cells after 71 division rounds, on 502².
  - I2: the Fig 10 start is 1024 cells after 141 rounds, on 402².
  - I3: n = 10 for Figs 7–10.
  - I4: "no CI" means χcc = χcM.
  - I5: Fig 13's quantity is the Float sum of accepted ΔH, chemotaxis included.
  - I6: the time axis includes the 100 relaxation MCS.
  - I7: Fig 10's legend contradicts its caption, so the flatter solid curve is read as the 1024-cell one.
- **Not pinned.**
  - Fig 13 magnitudes beyond √10, because we have no integer ΔH truncation.
  - Fig 12 before 100 MCS.
  - Fig 10 at very low D.
  - Fig 5 at r = 0 and 1.
  - Insets.
  - Figs 6 and 11.
- **Record.** `full-01b-*` is pending. Its FULL run is 1330 jobs, about 103 thread-hours (about 4.3 h at 24 threads), and it runs on the PC after the foam FULL. A runner implementer goes first.

## D-203 Foam: a pre-registered scan of a separate bulk scale κ_b (2026-10-09; maintainer ruling "Calibrate scan first", relayed by the 04 spec owner; under D-154, D-156, D-190)

- **What stays.**
  - The F1 displacement form.
  - The boundary κ = 2.497.
  - Strain-rate control is ruled out, because the paper gives γ in units of force (04b p.5822).
- **What changes.** The bulk Eq 7 term gets its own scale: γ = κ_b·β·y·G(t). κ_b is not stated in the paper (A-1) and is calibrated under D-156.
- **Pre-registered scan.** The protocol is frozen before anything runs.
  - (a) Ordered foam, β ∈ {1e-4, 1e-3, 5e-3, 0.01, 0.05}, a κ_b grid and a few seeds. Measured: first-T1 MCS, in paper MCS through τ.
  - (b) Fit target, from §3.2: β = 0.01 gives ≈ 4300 MCS and β = 0.05 gives ≈ 420 MCS, which is ε_y ≈ c·β·t with c ≈ 0.020–0.026.
  - (c) Consistency check: T1s occur at β ≤ 0.001, so Fig 9's N̄ > 0.
  - (d) Decision rule:
    - If one κ_b meets (b) within §3.2's ≈ 25 % calibration limit and satisfies (c), it becomes a D-entry. The test is then re-frozen and the 200 bulk jobs re-run.
    - Otherwise stop. The Eq 2 form is in question, the record stays provisional, and the question goes to Dr Jiang as the F1 hard gate.
- **V18.** It keeps its frozen window unless the paper defines that window by strain.
- **Running and reporting.** The scan runs on free PC cores after the first record lands. The scan table goes to the spec owner first.

## D-204 OpenVT submission package completed for the consortium repository and the manuscript (2026-10-09; maintainer: "yes, and make sure we finally have the submission package for the rveltz repo and manuscript", relayed by the spec owner; "rveltz" read as R. Vetter's consortium repository; under D-146, D-180, D-181)

- **Data: P6.15j's pending items become required.**
  - (a) A per-cell O1 recorder, writing `x,y,i,n` per save with spec 15 §3.1 names. Cases a, b, e and f are re-run on the PC from their recorded seeds. Each run's stop MCS and N must match `runs.tsv`, which shows the record was reproduced.
  - (b) O2 for case (b), regenerated from the re-run if `F5_O2_DIR` is gone.
  - (c) A3 shares over time (i = 0…3), derived from O1, for cases a and e, and for c and d where O1 exists.
  - (d) The package README gains the MIT line (D-181).
  - (e) The package test is re-frozen with every pending item required. The package is built outside git.
- **Manuscript.** The spec owner drafts `docs/design/research/openvt-manuscript-section.md`, and the coordinator checks its facts against the records.
- **Limits.**
  - O1 data are compressed per case and kept out of git.
  - Nothing is uploaded to the consortium repository until the maintainer says so. Write access (Q11) is Dr Jiang's to raise.
  - The maintainer is asked before any upload over about 100 MB.

## D-205 P6.4r-kb: κ_b scan protocol frozen (2026-10-09; coordinator, from the κ_b scan test author; implements D-203)

- **Frozen test.** `reproductions/04_foam_kb_scan.jl`, commit 830f72fb, sha256 `dc6de6bc…`.
- **Grid.** κ_b = 2.497·2^(i/2) for i = −8…14: 23 values, from 0.156 to 319.6.
  - i = 0 is D-190's setting and serves as a harness check: the medians there must land within ±25 % of the D-190 record's 455 and 40.
  - The bounds come from the D-190 record.
  - The √2 step is finer than the ±25 % window.
- **Seeds.** Ordered foams 1–3, 3 replicates each. τ is taken over foams 1–5, as in D-190. Every κ_b uses the same seeds.
- **Run caps.** 2^16 paper MCS for β ≤ 1e-3 and 2^14 above it. A run that never yields records −1.
- **Targets.** 4300 and 420 MCS, each within ±25 %. The 25 % is spec §3.2's "limits of this calibration".
- **Consistency check.** T1s at β = 1e-3 in at least 2 of 3 seeds. β = 1e-4 is recorded but does not gate.
- **Decision rule.**
  1. If exactly one grid value meets both targets and the consistency check, it is chosen.
  2. Otherwise, interpolate log–log on the median curves to get κ̂ for each target, and take their geometric mean. Both targets must hold there, and the consistency check must hold at the grid value just below it.
  3. If neither applies, the rule returns `nothing`: stop, and take the question to the F1 gate.
- **No model change.** κ_b is applied by the harness. The Eq 7 term reads only β, so no model change is needed.
- **PC cost.** 345 jobs, about 2–3 h on 24 threads. The scan runs after the 01b FULL, and its table goes to the spec owner first.
- **Prediction.** From the D-190 record, a pinning cliff is likely, so the rule may well return `nothing`.

## D-206 P6.15j: OpenVT package test re-frozen with every pending item required (2026-10-09; coordinator, from the package test author; implements D-204, amends D-180)

- **Frozen test.** `reproductions/15_openvt_package.jl`, commit 324cec82, sha256 `bb120203…`. Header-only manifest templates are in `test/reproductions/data/15j/`.
- **O1.** One zip per case, `Potts.jl_centroids_<case>.zip`, plus a package manifest. A new git-pinned record (`item = "P6.15j"`) holds `o1_manifest.tsv`, `archives.tsv`, `o2_manifest.tsv` and `runs.tsv`. These must agree save by save with the F3/F8 record.
  - Each member is hashed and scanned.
  - Spot members get their metrics recomputed and their neighbour histograms checked.
  - The case (b) stop x, y must equal its O2 file.
- **Also required.**
  - O2 sha256s.
  - A3 for cases a and e (c and d if they are in O1).
  - O3/O5 copied byte for byte from the sweeps record.
  - An MIT line in both READMEs (D-181).
- **Bulk directory.** The bulk files sit outside git, in `OPENVT_PACKAGE_BULK`. The build refuses a directory that is missing, inside git, or holds the wrong bytes.
- **Spec over consortium convention.** The test follows the spec where the consortium's existing submissions differ:
  - column names x, y, i, n (they use g);
  - the seed in the file name (they use directories);
  - loose O2 files (TST zips them).
  
  These differences go to the spec owner with the package. They are not changed here.
- **Size.** About 320 MB zipped at full precision (a ≈ 90, e ≈ 115, b ≈ 65, f ≈ 50, O2 ≈ 8 MB). That is above D-204's 100 MB ask-first limit, so building is allowed but uploading is not. Nothing goes to the consortium repository until the maintainer says so, and then only after asking about the size.

## D-207 P6.0bk2: tests for `SequentialCPM(; skip_interior = true)` frozen (2026-10-09; coordinator, from the rename test author; implements D-198)

- **New test.** `acceptance/p6_0bk2_skip_interior.jl`, commit 06eda5d4, sha256 `cdb1ee5d…`.
  - Recorded on cfdf8477: hashes for 10 short runs, each run under `BoundarySiteCPM`, `SequentialCPM` and `CheckerboardCPM`. Cases are 2D, 3D, frozen mask, divisions, foam with `NeighborOrder(4)`, Moore and VonNeumann overrides, and Barker acceptance.
  - `skip_interior = true` must reproduce these hashes. Two IR hashes of `sequential_mcs!` are pinned (Julia 1.12.6 only), so the default path is unchanged.
  - On `CheckerboardCPM`, `skip_interior` must either leave the trajectory bitwise unchanged or raise an `ArgumentError` ("not yet implemented").
- **Re-frozen, rename only.** `BoundarySiteCPM(…)` becomes `SequentialCPM(; skip_interior = true, …)`; no assertion changed. Files:
  - `p6_4b1_boundary_site.jl`, which now also asserts that `BoundarySiteCPM` is neither defined nor exported;
  - `p6_3j_euler_tracker.jl`;
  - `p6_4a1_copy_direction.jl`;
  - `reproductions/04_foam.jl`;
  - `reproductions/15_openvt_sweeps.jl`.
- **Still open.** D-198 item 3 (P6.0bk).

## D-208 P6.0ba: boundary-only reach test frozen (2026-10-09; coordinator, from the P6.0ba test author)

- **Frozen test.** `acceptance/p6_0ba_boundary_only_reach.jl`, commit be48776f, sha256 `1ce9e285…`. On the base: 121 pass, 23 fail. Every failure is the intended reach refusal, in testset 1.
- **The rule.** `CheckerboardCPM`'s preflight measures reach only over the relations the copy step reads: generated ΔH, commit, constraint and temperature, including edge energies. Relations that only boundary rules read do not count. Boundary rules are:
  - division `when` and its state rules;
  - `@link`/`@unlink` `when`;
  - `@before_mcs`/`@after_mcs`;
  - cell ODEs;
  - `@observed`.
- **Unchanged.** The compiler's declared `Footprint` stays as it is. A constraint or drive reading `Ball(2.0)` around `target` already declares read = 2 and is accepted; it is kept as a control. A hand-built `CPMFunction` keeps today's behaviour, which counts every relation.
- **Pinned.** Three Checkerboard trajectories, as bitwise digests recorded on the base.
- **Not pinned.** A declared relation that nothing reads. The fix will accept it; today it is refused.
- **Side finding, separate item.** A cell energy that gathers at a fixed site (`count(owner[n] == id for n in far(40))`) appeared in `total_energy` but not in the generated ΔH. Under investigation.

## D-209 P6.0ca: a σ-dependent gather in a cell or edge energy is refused at `mtkcompile` (2026-10-09; coordinator, from a diagnosis prompted by the P6.0ba test author; follows D-150, D-041)

- **The defect.** A gather in a `cells(…)` or `edges(…)` energy whose body reads something a copy changes appears in `total_energy` but not in the generated ΔH. The kernel's ΔH therefore differs from the true energy change, and Metropolis samples the wrong distribution. Example: `@energy cells => 0.1 * count(owner[n] == id for n in far(40))`.
  - Gather bodies that read something a copy changes: `owner[n]`, `kind[n]`, `x[owner[n]]`, or a site variable written on copy.
  - Measured: on a 12² oracle chain, all 78 targets inside `Ball(2.0)(40)` gave a wrong ΔH (off by 0.1). 45 of 387 accepted copies had a wrong ΔH.
- **Root cause.**
  - The `CellDomain` branch accepts gathers with no check (src/compile.jl:211–215), and the `EdgeDomain` branch runs only `_check_static`.
  - `_cell_delta` cancels the gather, because the gather is unchanged in its substitution (src/compile.jl:685–693).
  - Cell terms are evaluated only for `old`/`new` (src/codegen.jl:283–298).
- **Ruling.** Such gathers are refused at `mtkcompile` with an `ArgumentError` that names the statement, as D-150 does for the cell-scope contact fold and as sites and clusters already do. Gathers whose body reads only static site or field values stay allowed. The accidental contact-scope error "cannot index `owner′`" becomes the same clear refusal.
- **Exposure.** No shipped model, reproduction or docs page uses the form. The P6.0at fingerprint fixtures and P6.0ba's copy-step edge fixtures do use it, so they are re-frozen through the P6.0ca test author.
- **Self-check gap.** AUTHORING §4's "generated `total_energy` self-check" is a test helper that runs on listed models only. The refused forms, and a static-field gather, get a ΔH oracle test. AUTHORING §4's wording is corrected to say this.
- **Later, optional.** An exact local ΔH for the self-comparing form (`owner[n] == id`): a guarded `target ∈ R(s0)` block, with each side's term evaluated jointly with the volume delta. A global recompute is rejected (O(N) per copy).
- **Separate rough edges, not in this item.**
  - A fixed-site anchor given as a parameter (a Float64 parameter gives a `MethodError` in `coordinates`; `::Int` parameter syntax fails at macro expansion).
  - AUTHORING §4 lists a `model` energy domain that does not exist.
- **Freeze (P6.0ca test author, commit 7df0cc95).**
  - **New test:** `acceptance/p6_0ca_gather_energy.jl`, sha256 `83cce600…`. A refusal is an `ArgumentError` containing "a copy changes" and "in @energy <domain>", checked at `mtkcompile` and at `PottsProblem`. It covers 26 refused forms, 6 accepted static gathers, each with a ΔH oracle (0 mismatches over 3000 attempts), the GranerGlazier oracle, and GranerGlazier/OpenVT fingerprint and trajectory pins. On the base: 83 pass, 77 fail, and every fail is the missing refusal.
  - **Re-frozen, with fixtures moved to valid forms that keep each test's intent:**
    - `p6_0at_relation_fingerprint.jl` (`a1964317…`): the cell energies read the static `q` map through `volume`.
    - `p6_0ax_gather_scan.jl` (`9a4dc06b…`): the energy and edge folds read `q`. Two fingerprint pins were re-recorded on the base, "at energy Moore(1)(40)" 0xfc8f…→0x674d… and "edge far=Moore(1)" 0xef5c…→0xe970…; the hand values are unchanged.
    - `p6_0ba_boundary_only_reach.jl` (`a559af4a…`): the copy-step edge fixtures read `0.1·distance·count(q[n] == a/b …)`. ΔH still reads `ctx.far` beyond the declared `Footprint(read = 1)`, so the reach refusal stays. That refusal is conservative, since no copy writes what is read. Base results are identical to D-208.
- **Widened after review (2026-10-09; coordinator).** The P6.0ca review found the same defect on routes outside gather bodies. Each gives a silently wrong ΔH on the oracle; the worst error is 1.0. These are refused too, with the same D-209 message:
  1. **A σ-dependent gather anchor.** Example: `far(owner[40] + 39)`; the anchor must be static.
  2. **σ read at an explicit site outside any gather in a `cells` or `edges` term.** Examples: `owner[40] == id`, `y[owner[40]]`, `kind[…]`.
  3. **The same reads in a `contacts` term.** `owner[i]`/`kind[i]` with an explicit index are refused instead of hitting "cannot index `owner′`". The bare pair names `owner`, `owner′`, `kind`, `kind′` stay allowed.
  4. **Indexed copy-varying cell builtins or on-copy cell variables in cell terms.** Examples: `volume[id]`, `surface[id]`, `y[id]` with `@on_copy y[new]`. These crash today at `PottsProblem` with an internal "cannot index …" error. They get a clear `ArgumentError` that suggests the bare form, which is correct and passes the oracle.
  
  Follow-ups, not in this item:
  - over-refusal of a bare on-copy pair value inside a contact gather;
  - message cosmetics (`(t)` suffixes, vector names);
  - kind names in `show`/`@extend` output;
  - doc wording on what a fold may read.
- **Re-frozen for the widening.** Commit 174bc91e, sha256 `eab48311…`. New section 5 has 21 refused fixtures; on the implementation head they give 69 reds. New section 6 holds the controls, whose ΔH oracles are exact. The original 160 checks are unchanged. `kind[40]` in cells and contacts must carry the D-209 wording; today it raises the older "needs a site" message.
- **Second review round (2026-10-09; coordinator).**
  - **Also refused.** An explicit-site read of a copy-written site variable, outside any fold, in every domain. Examples: `act[40]` where `@on_copy` writes `act`, and `tag[40]` for a `clear_on_ownership_change` variable. On the oracle this was accepted with a silently wrong ΔH: 69 mismatches, worst error 9.3 (in contacts). The bare `x`/`x′` pair reads in contact terms stay allowed.
  - **Kept allowed.** The bound variable of a population fold (`for c in cells`, `for s in sites`). `sum(volume[c] for c in cells)`, `sum((owner[s] == 1) for s in sites)` and an on-copy `y[c]` were exact before (0 mismatches) and the whole-term walk had refused them. They are exempt again, as D-041 makes them exact.
  - **Cosmetics.** `kind[id]` gets the "read it bare" hint. AUTHORING names the indexed `euler`/`pieces` family. energy.md says the bare quantities are fine inside a fold too.
  - **Re-frozen.** Commit 9dc7da51, sha256 `7ff52c90…`, 302 checks. New section 7 has the refusals and section 8 the population-fold and bare-pair controls. On a6239bad: 286 pass, 16 fail, all in sections 7–8.

## D-210 Foam κ_b scan: no single bulk scale fits; D-203 (d) "stop" (2026-10-09; spec owner confirmed the coordinator's reading; under D-203, D-205)

- **Result.** The pre-registered decision rule returned no κ_b, with the reason `pinning_cliff`. The record is `reproductions/data/04/kb-scan-2026-10-09/`; its README holds the table.
  - The harness check holds: at κ_b = 2.497 the result is 451 / 39, against 455 / 40 in the D-190 record.
  - At β = 0.01, t_first jumps from no yield to 1691 between κ_b = 1.248 and 1.766, so the target of about 4300 is unreachable.
  - The β = 0.05 target is met near κ_b ≈ 0.5, but there β = 0.01 never yields.
  - T1s at β = 10⁻³ need κ_b ≳ 14.
- **What follows.**
  - The Eq 2 form under bulk shear is in question, and the 04 record stays provisional.
  - The pinning-explained deviation rows (V11a, V11c, V12, V13a, V14a, V14b, V15a, V15c, V15d) now give that cause, with the author question marked "asked (F1)".
  - F1 on our open question list is sharpened.
- **Interpretation** (spec 04 §7 A-1, spec owner). At T = 0, a position-independent per-flip bias competes against integer J barriers, so it must depin at a threshold. The paper's smooth β-dependence down to 10⁻⁴ therefore needs one of two things:
  - a site-varying bias, as the literal γ·x_i form gives; this conflicts with Fig 3c's γ0/J scaling;
  - or a finite T in the bulk runs.
  
  The boundary-shear and bulk-shear modes may not have shared one form.
- **No further foam runs until F1 is answered.** In particular, no finite-T or literal-x_i variant is tried on our own.

## D-211 OpenVT: the 9 Oct 2026 manuscript draft is the new target (2026-10-09; maintainer: "this is the latest openvt paper. lets see if theres anything thats changed make this the new target manuscript", relayed by the spec owner; under D-146, D-185, D-204)

- **Target.** The 9 Oct 2026 draft (14 pp) replaces the earlier manuscript as M. The PDF stays local and is never committed. Spec 15 §1.2 records the full delta.
- **Unchanged** (text diff and rendered pp. 1–4):
  - Figs 1–4, Fig 6, the §2 schema and protocol, Eqs 10–12, Tables S1–S5.
  - The empty §4.1.1–4.1.4, and Code Availability TODO.
  - The two division statements, so Q25(a) stands.
  - No model or parameter changes, so every frozen record stands.
- **New work.** Adopt only what holds up.
  - **R1.** Fig 7 becomes a grid of colonies, framework × γ multiple (1.1×–20×):
    - each colony at 10⁴ cells, coloured yellow (no inhibition) or teal (surface-inhibited);
    - a black concave-hull tissue outline (a tissue outline, not a cell outline; D-185);
    - a centred numeric label.
    
    The Potts row is 5×/10×/20× from `sweeps-2026-10-08/f7/` (O5), so it is a render only.
  - **R2.** A new Fig 8 is the same grid for β (yellow, or red for area-inhibited), with the Potts row at β = 0.625, 0.9375, 0.9875, 1.007 and 1.0212. These colonies are in no record, so they need five runs to 10⁴ cells with an O5 writer on the PC. Replay the sweep's seeds at those β if the bracket runs allow it; otherwise use new pre-registered seeds.
  - **R3.** The metrics figure is relabelled Fig 8 → Fig 9 on the page and in the package README. Record names stay.
  - **R4.** Fig 5 uses shared distance bins with edges 0, 18.6, 37.2, 55.8, 74.4 and 93. Our row is re-rendered on them; the V4 verdicts are unaffected.
  - **R5.** The quantity behind the Fig 7/8 labels is unstated. Before rendering, test whether it is the concave hull's C/C_circle: run metrics.cpp's hull on G's CC3D Fig 7 colonies and compare with the printed 1.68, 2.14 and 2.89. Use it only if it matches. Otherwise the label goes on our open question list (Q26). Raw G files never enter git.
  - **R6.** Table 1 adds a Chaste VM row. Our T1 bands stand.
- **Package.** The D-204 package's required figures gain R1, R2 and R4. That re-freezes the package test through a test author.
- **Correction (2026-10-09).** The label question is Q26, not Q24 (Q24 is crushed cells). The division-trigger question is Q25, not Q23 (Q23 is the TST detail). Spec 15 §7 now lists both.

## D-212 P6.15k: tests for the 9 Oct manuscript frozen (2026-10-09; coordinator, from the P6.15k test author; implements D-211)

- **Frozen tests (commit f920d7db).**
  - New: `reproductions/15_openvt_d211.jl` (`6755ce98…`).
  - Re-frozen: `15_openvt_page.jl` (`4b026fc7…`) and `15_openvt_package.jl` (`0703ef1c…`).
  - Every red on the base is something not yet built. The old checks stay green.
- **R1 (Fig 7 γ grid).** The Potts row (5×/10×/20×) is drawn from the sweeps record's f7 O5 colonies:
  - colours: yellow, teal for inhibited, and a black concave hull (concavity 1.5, lengthThreshold 0, centroids);
  - the renders go into the sweeps record beside its pinned files.
- **R2 (new Fig 8 β grid).** Five runs replay replicate 1 of the sweeps T1 points at β = 0.625, 0.9375, 0.9875, 1.007 and 1.0212:
  - seeds 160000000 + 100q + 1, with the sweeps cap of 210335 MCS;
  - each run must equal its row of the sweeps `runs.tsv` (stop MCS, N, return code);
  - replay is verified on the Mac: β = 0.625 reproduces MCS 11389, N = 10005, and a γ colony reproduces its O5 bytes exactly;
  - the new record is `data/15/f8beta-<date>/`, coloured red for inhibited.
- **R3.** The metrics figure is "Figure 9" on the page and in the package READMEs. Dated change-log rows are exempt.
- **R4.** The F5 record gets a re-render on the shared edges 0/18.6/37.2/55.8/74.4/93. Its verdict files must stay byte-identical, so V4 is unchanged. Summed over distance bins, the counts must equal `hist.tsv`.
- **Labels (Q26; first written Q24, corrected in D-211).** M's label quantity is unknown: no candidate matched (R5). The panels carry no number. Each Potts colony's C/C_circle (metrics.cpp roughness 1) is shown to two decimals in the caption or a table, with a note that M's quantity is unstated and on our open question list. Our values for Fig 7 are 1.38, 1.91 and 2.22.
- **Package.** `figures/fig5.png`, `fig7.png` and `fig8.png`, the β O5 files, and the P6.15k record become required.

## D-213 OpenVT: maintainer rulings on Q25, Q26/Q15 and Q11 (2026-10-10; maintainer: "q25: paper holds provenance over the tst implementation. current division trigger is good. q26&15: see if an agent can decipher this. q11: we just need to make our data easy enough to email to rveltz later on", relayed by the spec owner; under D-146, D-204, D-211)

- **Q25 is closed and not asked.**
  - Division stays at actual A ≥ X·A*(0), as M says. The other frameworks' departures from Table S1 are their own.
  - Page 15 and the package README say "M is followed (actual area); the released TST model divides on target area", with no question attached.
  - The deviation rows keep their reading and are marked "not asked (maintainer ruling: M over TST)".
- **Q26 (the Fig 7/8 label) and Q15 (the Fig 5 unit) stay open.** The spec owner is running a read-only analysis on the consortium data to reverse-engineer both. Nothing changes unless it finds an exact match.
- **Q11 is replaced.** No repository write access is needed. The package must be easy to email to R. Vetter later:
  - **(a)** a core zip of ≤ 20 MB: READMEs, parameters, model source, O3/O4/O5, the per-run metrics and neighbours, A3, Table S5, Table 1, figure PNGs, provenance and manifest;
  - **(b)** the bulk O1 per-cell series (and O2 if large) as one zip per case, attached to a public GitHub pre-release of Potts.jl, each under 2 GB. The core README links them by URL and sha256;
  - **(c)** a plain-text cover note, EMAIL.md, listing what is attached and what is linked, the units (R; a cycle is 775 MCS), the open questions Q15 and Q26, and the deviations. The maintainer pastes it; nothing is sent by us;
  - **(d)** a generator option, `split = :email`, that writes `core.zip` and `bulk/` deterministically and reports both sizes, with size assertions added to the package test through a test author.
  - Creating or uploading the release asset needs the maintainer's OK at that moment.

## D-214 OpenVT: "Potts.jl (checkerboard)" as a separate framework entry (2026-10-10; maintainer: "i think we should commit to the \"Potts.jl (checkerboard)\" seperate entry, but still do the statistical checks. quite frankly, none of these platforms are statistically perfect, but they do have understanding of their deviations."; under D-008, D-051, D-146, D-211, D-213)

- **Two Potts.jl entries.** The OpenVT submission carries two entries:
  - "Potts.jl", produced by `SequentialCPM`. This is today's data and is unchanged.
  - "Potts.jl (checkerboard)", produced by `CheckerboardCPM`.

  Each entry has its own framework token, colour, legend line, F1 panel, "Implementation in …" subsection and results folder. Both entries use the same model source, the same parameters and the same MCS clock, with distinct seed ranges. The folder-safe form of the token follows the conformance audit's naming rules.
- **The statistical checks characterise; they do not gate.** No platform is statistically perfect, but each understands its deviations.
  - The checks compare the F3–F8 metrics and the O1 summaries under the two algorithms, across seeds, for cases (b) and (f) first.
  - Each difference beyond the seed spread is a deviation row with a cause: update order, colour-lagged totals (D-029), claim widening or Bernoulli thinning (D-051). These rows go in the entry's deviations table, in the same form as the TST/M rows.
  - A difference with no understood cause is investigated as a possible bug before the full runs.
- **Compute: the GPU** (maintainer, same day: "oh and definitely do it on gpu"). The checkerboard entry runs on the PC's GPU (ROCm/AMDGPU), since that is the backend `CheckerboardCPM` exists for (D-008). If the model cannot launch there or falls back to the host planner, that is a blocker to fix, not a reason to switch to CPU. The characterisation compares GPU checkerboard against CPU sequential.
- **Packaging.** P6.15l stays sequential-only, but its generator takes the framework token as a parameter so that the second entry drops in. The email package (D-213) gains the second entry once P6.15m lands.
- **Open question Q27.** The colour for "Potts.jl (checkerboard)". The spec owner proposes a colour in the lattice family, next to the Q18 colour.
- **Unchanged.** Telling the consortium remains Dr Jiang's. Nothing goes to G until the maintainer says so.
- **Spec additions** (spec owner, same day; spec 15 §1.3, §4.0.2, §7 Q27):
  - **Its own time scale.** The checkerboard entry gets its own F2/Table S5 chain calibration, because T in MCS is a property of the update algorithm. If T(λ = 2) differs significantly from 156 MCS, its own 5T is the cycle; otherwise 775 MCS is kept. The record states which was used and why.
  - **Placement.** Each "Potts.jl" slot in the Lattice block gets a "Potts.jl (checkerboard)" slot directly after it.
  - **Folder token.** The proposed folder and file token is `Potts.jl-checkerboard`, for `results/Potts.jl-checkerboard/{Relaxation,Monolayer}/`. It is subject to the conformance audit's naming ruling.
  - **Q27.** The proposed colour is RGB 0,109,44, which is ΔE ≥ 48 from every colors.tex entry. The fallback is 8,29,88 with dashed lines and a hatched banner. Q27 also asks whether the consortium accepts two entries from one framework (precedent: Chaste OS log/quad).

## D-215 OpenVT package conforms to G's scripts where the manuscript is silent (2026-10-10; coordinator, from the conformance audit; maintainer: "we should make sure our data is in the correct form for a submission with manuscript and their repo"; under D-146, D-206, D-211, D-213, D-214)

The audit read the 9 Oct manuscript and G at 14fa42c, and ran G's own postprocessing scripts unchanged on a package we built. The manuscript fixes only the O1 content: a headed CSV per time point, one row per cell, with `x,y` in R, `i` in 0–3 and `n`. Everything else follows G, because G's scripts hard-code it. Each change below was reproduced against G's scripts. Folded into P6.15l, which is re-frozen through its test author:

1. **O1 columns `x,y,i,n,g`.** `g = (i == 0)`. The manuscript's columns are kept, and `g` is appended because `metrics.cpp:101-130` exits with "Missing column g." This replaces D-206's "spec over convention" for this item. The existing files are rewritten in post-processing; no re-run is needed. With `g` added, G's unmodified `run()` matched our measurements on 257 of 257 rows (rel. 4.8e-6).
2. **Measurement header `R`, not `r`.** It becomes `MCS,t,N,R,A,C,w,g`, because `metrics.tex` reads `y=R`.
3. **O2.** `k = 0…99`, because the Fig 5 notebook uses `range(0,100)` for any head not in its TST/Artistoo/Morpheus branch. It is zipped as `<token>_5T_MonolayerGrowth_1000_Data.zip` with the folder inside, as every precedent is.
4. **O5 names give both parameters:** `<token>_beta_<β>_gamma_<γ>_<MCS>MCS.csv`, following TST and CC3D.
5. **O1 archives.**
   - Zip names are descriptive: b → `<token>_No_CI_stochastic.zip`, f → `<token>_No_CI_deterministic.zip`, e → `<token>_beta0.8_gamma0.0.zip`, and a gets a descriptive name chosen by the test author.
   - Inside each zip, files sit in `<stem>/s<seed>/` directories, and the seed stays in the file names.
6. **Table 1.** `Monolayer/<token>_table1.csv` is added to core, as D-213 already listed.
7. **Email split.**
   - Measured core without changes is 19.43 MB. The O2 zip and the O1 manifest CSV move to the bulk side, and the test asserts core ≤ 20 MB.
   - core.zip unpacks at G's root (`implementations/<token>/`, `results/<token>/`). The bulk zips are dropped into `results/<token>/Monolayer/` and left zipped.
8. **README/EMAIL notes.**
   - `run_metrics.sh` uses `seq 0 10000`, so it drops files with MCS > 10 000; our precomputed measurements are complete.
   - The 114 MB zip will probably need LFS on G's side.
   - Lengths are in R, and the origin is the lattice centre; G's scripts are translation-invariant.
   - Only R is shipped, no px.
9. **Framework token** (amends D-214). The audit's tests: a space breaks `run_metrics.sh` (unquoted expansions); a dot works everywhere. G's precedent is Chaste: `Chaste_OS_Log` folders, with "Chaste (OS logarithmic)" only in legends.
   - Folder and file token: `Potts.jl_checkerboard`. This supersedes the spec's `Potts.jl-checkerboard`.
   - Legend and banner text: "Potts.jl (checkerboard)".
   - Colour keys: `PottsJL` and `PottsJLcheckerboard`.
   - The checkerboard implementation folder holds a README and its runner, and points to the shared model in `implementations/Potts.jl/src`.
   - Every G script hard-codes its framework list, so each entry needs one line added on their side whatever we call it. This goes in EMAIL.md.

Already conformant (no change): O3, O4, the O6 neighbours, A3, the closeup, the implementation folder and the units. The optional O2 header and zero neighbour rows are not adopted.

## D-216 P6.15m m1: checkerboard characterisation tests frozen (2026-10-10; coordinator, from the P6.15m m1 test author; implements D-214, D-215 item 9)

`lib/PottsModels/test/reproductions/15_openvt_checkerboard.jl` (sha256 e8117f7b…). The file has three tiers:
- rules on synthetic data, which always run;
- the API, marked `@test_broken` until it exists;
- the record, marked `@test_skip` until `data/15/checkerboard-<date>/` exists. Checking a record needs no GPU.

**Rule.** Welch z between the GPU checkerboard and the CPU sequential arms. A row is "beyond the spread" when |z| > 4.42: a family false-alarm budget of 1e-3 over at most 100 checks, following P6.4b1's convention. With n = 100 seeds per arm for cases b and f and for the λ = 2 calibration, this detects a shift of about 0.63 seed sd.

**Metrics.** 33 per case:
- `L@0.5…8.5`
- `r@` and `A@4.5…8.5`
- `t_stop`, `r_stop`, `A_stop`
- `sync@0…3`
- `C_rel_end`, `w_end`, `g_end`
- O1.n_mean, n_sd, n6, i0 (range-checked only)

The reference is the existing f3-f8 record; there is no sequential re-run.

**Time scale.** The cycle is 5·T(λ = 2) if the z rule flags T(λ = 2) against the sequential crossings, else 775. The record states the reason, naming 156.

**Causes.** The vocabulary is spec §1.3's four classes ("update order", "colour-lagged totals", "claim widening", "thinning") plus "under investigation". Every flagged row needs a deviation row, and every deviation row must be flagged. A `status = "final"` record may carry no "under investigation" row; this is the bug-chase rule.

**Record layout.**
- `provenance.toml` with `algorithm` (CheckerboardCPM), `algorithm_reference` (SequentialCPM), `backend` (AMDGPU/ROCm), `device`, and `host_planner_fallback = false`.
- `runs.tsv` with `planner = "device"` on every run. Its seeds are disjoint from every committed data/15 seed.
- `meta.toml`, `metrics.tsv`, `comparison.tsv` and `calibration.tsv`.
- The entry's deviations are in `entry/deviations.tsv`, with no top-level deviations.tsv or verdicts.tsv, so that the sequential entry's page and package tables stay unchanged until m4 decides how both are fed.

**Negative controls.** A shifted metric is flagged alone. Splits of a single law flag nothing, including the real odd and even sequential seeds. A time miscount of 1.1× flags `t_stop`.

**API.** Two new `public` names in PottsModels: `openvt_spread_compare(ref, alt; z = 4.42)` and `openvt_spread_table(ref::AbstractDict, alt; z)`.

**Tokens.** "Potts.jl (checkerboard)" and `Potts.jl_checkerboard` are constants at the top of the file.

## D-218 P6.15m m1 re-frozen after adversarial review (2026-10-10; coordinator, from the m1 reviewer and test author; amends D-216)

`15_openvt_checkerboard.jl` is re-frozen (e0a99aff…). The implementation fix 430a9192 makes a constant sample's mean exactly its value.

- **Interpolated reads.** `L@τ`, `r@τ` and `A@τ` are interpolated linearly in t between the saves around τ. The end metrics (`r_stop`, `A_stop`, `C_rel_end`, `w_end`, `g_end`) are interpolated where log₂N crosses log₂(0.95 cells). Without this, the save grid alone could flag a row: a 39-MCS phase shift gave |z| up to 14.9. New controls: the phase-shifted and finer grids, synthetic and on the real seeds, flag nothing.
- **Rule.** A row is beyond the spread when |z| > crit(ν), the two-sided Student-t quantile at α = 1e-3/103, with ν = min(n_ref, n_alt) − 1. That gives 4.66 for 100 seeds and 8.86 for 10. It supersedes D-216's 4.42. `comparison.tsv`'s `beyond` column uses these values.
- **Cases and metrics.** The cases are exactly a, b and f, with 34 metrics each: D-216's 33 plus `lost` = divisions + 1 − live at the stop. That makes 102 rows plus the T(λ = 2) row. Case (a) is required because the GPU probe found about 5× more crushed cells under CheckerboardCPM in case (a): about 4,000–4,300 lost against 824 for seed 15701.
- **New record files.** `runs.tsv` gains `divisions` and `live` columns. `reference_runs.tsv` is a CPU SequentialCPM replay of every P6.15f seed of a, b and f, whose stop MCS and N must equal P6.15f's. m3 therefore includes this replay on the PC.
- **Time scale.** T_lambda2 must lie within 2·sd/√n of the mean of `calibration.tsv`'s λ = 2 crossings.
- **Bug-chase.** In a final record, "under investigation" anywhere in a cause fails. Cause parentheticals may only be `(D-NNN)`.
- **Pinned references.** The sequential references are `f3-f8-2026-10-08` and `calibration-2026-10-05`. The test checks the latest "final" checkerboard record, or else the latest.
- **Page test (g) rules mirrored.** The commit, `dirty_tracked = false`, a runner inside the record with its sha256, the test and manifest sha256s, and the allowed file kinds, each ≤ 10 MB.

## D-220 P6.15m: the checkerboard's extra crushing is claim-conflict thinning, not a bug; the entry runs on its own calibrated T (2026-10-10; coordinator, from the P6.15m investigation; amends D-214)

- **Finding.** Under `CheckerboardCPM` (4 colours here, Moore(1), stride 2), each cell changes at most once per colour, by the D-008 claim rule. Only about 27% of accepted copies commit. Case (a) at 5k cells: 5,534 of 20,243 accepted per MCS, against 20,126 committed in sequential. So copies advance about 3.6× slower per MCS, while A* growth and division stay on the MCS clock. Colonies are therefore more compressed (A*−V ≈ 56 against ≈ 30 at 5k cells) and lose about 4,100 cells against about 865, and they reach 10⁴ cells about 15% later.
- **Not a bug.** ΔH matched brute force on 16,605 committed copies (max 3.3e-12, 0 mismatches). The volume trackers equal recounts, and no claim was violated.
- **Ablations.**
  - More colours: 9 → 16 → 64 colours bring the loss down to the sequential level.
  - Slower sequential: sequential with 0.3·N attempts per MCS reproduces the stock checkerboard (3,747 lost, stop at 13,577).
  - What remains at 64 colours (≈ 570 against ≈ 860) is the update-order class, in the other direction.
- **Cause wording** (corrects D-214 and spec 15 §1.3).
  - The class is **thinning of conflicting accepted copies (D-008 claims)**. D-051's Bernoulli thinning is for fractional `attempts`, which is compiled out here.
  - "Colour-lagged totals" contributes nothing to this model: volumes update at commit, and the claims keep ΔH exact.
- **Ruling: the entry runs on its own calibrated time unit, with time-dependent parameters converted by it.**
  - M defines time in units of the mechanical T and the growth rate per T (C1, C16: α = π/5 R²/T = A₀/(5T)). Every framework calibrates its own T on the chains (§4.2).
  - The checkerboard entry therefore runs the F2 chain calibration first. If T_cb(λ = 2) differs significantly from 156 MCS (D-218 rule), the cycle is 5·T_cb and α = A₀/(5·T_cb) per MCS. Otherwise both stay at 775 and 50/775.
  - The record states T_cb, the cycle and α.
  - This is the manuscript's own time mapping, not a tuning: the algorithm is unchanged (stock 4 colours, no extra sweeps). Differences that remain after the time mapping are characterised under D-218.

## D-221 P6.15m m3 review rulings (2026-10-10; coordinator, from the m3 adversarial review; under D-218, D-220)

1. **Attribution evidence.** The evidence for the "thinning (D-008)" rows is the **direct stock 4-colour vs 64-colour contrast at the same clock** (29 of 31 rows |z| > 5.96), not "64 colours removes it". A row not being flagged at n = 20 does not show the effect is gone. The ablation is re-run so that each arm uses its own calibrated time unit:
   - the 64-colour arm calibrates its own chain T and runs at 5·T_c64;
   - the stock arm runs at its record cycle of 870.

   That re-run decides the "+ update order" labels: the opposite-sign 64-colour remainder counts as update order only where it stays beyond the spread at the arm's own T. Otherwise all rows carry the same label. The deviation text states the contrast, the remainder's sign and its size.
2. **Chain colouring is accepted and disclosed.** On M's 150 × 5 periodic chain, stride 2 gives 6 colours, because 5 is not a multiple of 2. This is the algorithm's own colouring on the calibration geometry, and the protocol is otherwise identical to the sequential calibration, so the result stands. meta, provenance and the deviation text say "6 colours on the chain, 4 on the monolayer". The next chain run records accepted and committed copy counts, so that the chain's commit fraction is measured rather than asserted.
3. **Wording.** Three rows (a O1.n_mean, b O1.n_mean, f A@5.5) are same-sign but not flagged in the stock ablation arm. Their wording says so.
4. **Ablation auditability.** The per-seed ablation metrics are committed, and provenance gains an `[ablation]` block with the commit, the runner sha256, the device and the dirty flag.

## D-222 P6.15m m4: tests frozen for both entries in the package, the email split and page 15 (2026-10-10; coordinator, from the m4 test author; under D-214, D-215, D-217, D-219–D-221)

`reproductions/15_openvt_entries.jl` (5f4b8fc2…).

- **API.**
  - New constants: `OPENVT_CHECKERBOARD_TOKEN = "Potts.jl_checkerboard"` and `OPENVT_ENTRIES`.
  - `openvt_submission_package(...; entries = (OPENVT_FRAMEWORK_TOKEN,))`. The default is unchanged (sequential only), so the P6.15j/l frozen tests stay valid. The two-entry build is opt-in; making it the default later needs a re-freeze.
  - Invalid `entries` (the checkerboard alone, unknown tokens, duplicates, an empty list) raise `ArgumentError` before anything is written. The keyword composes with `split = :email`.
- **O1 is produced for the checkerboard entry.** It is the one output M prescribes, and G's Fig 9 pipeline reads it.
  - m4 includes a GPU replay on the PC of every checkerboard record seed for cases a, b and f. The replay must match each run's stop MCS and N, and N at every save.
  - Its output is a new record `data/15/o1cb-<date>/` with three bulk zips named `Potts.jl_checkerboard_{beta0.0_gamma0.0,No_CI_stochastic,No_CI_deterministic}.zip`.
  - A non-deterministic replay is escalated, not tolerated.
- **Not produced for the checkerboard entry,** listed in its README: O2/F5, O3/F6/Table 1 (no sweeps), O5/F7–F8, case (e), the 11+10 chain, λ ≠ 2, and the F1 closeup.
- **Checkerboard package folder.**
  - `implementations/Potts.jl_checkerboard/` holds the README, parameters.csv (α = 50/870, cycle 870, T = 174, CheckerboardCPM) and the record scripts. It points to `implementations/Potts.jl/src`.
  - The results are the allowed list in the test: O4 at λ = 2 with its Table S5 row, O6 for a/b/f with t = MCS/870, the neighbour files, A3 for case a, and the O1 zips with the manifest.
  - The README gives the legend, the colour key `PottsJLcheckerboard` and 0,109,44 (Q27, as a proposal), the time scale, "31 of 102" with the cause text, and the deviations table.
  - It contains no "?" and no Q19/Q20/Q21/Q25/Q28.
- **Two-entry email split.** core.zip ≤ 20 MB (prototype 15.8 MB) and 10 bulk files, deterministic. The sequential subtrees are byte-equal to the default build except for its two READMEs. EMAIL.md describes both entries: 870 MCS (T 174 against 156), the cause summary and the deviation count. It contains no "?" and no "compiler" (the mechanical form of D-219).
- **Page 15.**
  - A "Potts.jl (checkerboard)" section after Deviations, giving the record, the time scale, "31 of 102", the deviations table and the D-220/D-221 cause text.
  - Figure slots directly after Potts.jl's: fig2 (calibration), fig3 and fig9. They are rendered by `plot_*.jl` scripts inside the checkerboard record.
  - It mentions the Table S5 T = 174 row.
- **Size watch.** `o1cb/o1_manifest.tsv` is about 9.3 MB against the page test's 10 MiB per-file limit.
- **Branch sync.** feat/p6-15m is merged up to monorepo, to bring in P6.15l, before m4 is implemented.

## D-223 P6.15m: the checkerboard entry is gated; the maintainer decides inclusion at the end (2026-10-10; maintainer, asked directly: "Gate it, I decide at the end"; relayed position from the spec owner; amends D-214)

- **Gate.** "Potts.jl (checkerboard)" goes into the consortium submission only if the maintainer includes it after seeing the comparison against the consortium's spread on three figures:
  - Fig 3 (the N, r and A curves);
  - Fig 6 / Table 1 (the thresholds);
  - Fig 9 (Categories 1–3).

  Otherwise only the sequential entry ships, and the checkerboard stays a characterisation result in our docs and the Potts.jl paper ("the checkerboard needs its own T, and here is why").
- **For the gate.** Fig 6 and Table 1 need checkerboard β/γ sweeps at the entry's own T and α (new P6.15m m5, GPU). m4 keeps the two-entry build opt-in (`entries`, D-222), so with the default unchanged the package is byte-identical to today's sequential-only build.
- **Q27 is raised only if the entry is included.**
- **Kept regardless:**
  1. A CheckerboardCPM docs note. One checkerboard MCS is not one sequential MCS: with 4 colours only about 27% of accepted copies commit. Time-dependent parameters (growth rates and similar) therefore need the algorithm's own calibrated T, or more colours. The note cites the D-220 ablations (64 colours; sequential at 0.3·N). This is new item P6.15m-doc.
  2. The ΔH brute-force check (16,605 copies, 0 mismatches) and the exact-tracker evidence are kept in citable form in the checkerboard record, as GPU-correctness evidence for the Potts.jl paper.

## D-224 P6.15m: calibrate the checkerboard T at the production colour count (2026-10-10; spec owner's catch, coordinator ruling; supersedes D-221 item 2)

- **The problem.** D-221 accepted a T_cb measured on the 150 × 5 periodic chain, which has 6 colours (stride 2 on 5 rows), while the monolayer runs with 4. The commit fraction, and with it the copies per MCS, depends on the colour count (D-220: 64 colours restore sequential), so a 6-colour T does not compensate a 4-colour monolayer. The m3 numbers fit this: case (a) still loses about 4,011 cells after the α change, and 174/156 = 1.115 is nowhere near the commit deficit of about 3.6× at 4 colours.
- **Ruling.** T_cb is calibrated on a chain geometry that gives the production colour count (4). We use spec 15 §4.2 variant P1b, TST's own setup: 150 × 7, the 5 chain rows plus 2 frozen border rows, closed in y.
  - Closed y at stride 2 gives no singleton tail colours.
  - The sequential T is re-measured on the same P1b geometry, so that the z test compares like with like.
  - The calibration record states the colour count. The runner asserts calibration colours == production colours.
- **Then.**
  - The m3 cases (a, b, f) and the D-221 ablation are re-run at the new T_cb and α = A₀/(5·T_cb).
  - The m4 frozen test (D-222), which pins 174/870, is re-frozen with the values from the record. Its test author keeps the values parameterised from the record.
  - m5 sweeps wait for this.
- **Answer to the gate if it fails.** If the 4-colour T_cb still does not close the (a)/(b)/(f) gaps, then M's chain calibration cannot absorb claim thinning for this model. That is the characterisation result, and it is reported as such.

## D-225 P6.15m: the checkerboard is left out of the OpenVT submission and kept in our docs (2026-10-10; maintainer: "ok we can leave checkerboard out of the submission, but keep it in the docs"; closes the D-223 gate; amends D-214, D-222)

- **The submission is sequential only.** "Potts.jl" is the one entry. The package, the email split, EMAIL.md and the bulk files stay as merged in P6.15l, with no `entries` switch and no checkerboard parts. Q27 (colour, two entries) is withdrawn and never raised. m5 (the gate sweeps) is cancelled. No checkerboard O1 replay is made.
- **Kept in our docs.**
  - The checkerboard characterisation stays as a section of page 15 and in the Potts.jl paper material: the calibration at the production colour count (D-224), the comparison table, the deviations with causes (D-220/D-221), and the ΔH brute-force evidence.
  - The CheckerboardCPM manual note (P6.15m-doc) stays.
  - The record is finished under D-224, since the docs should show the correctly calibrated result.
- **m4 is re-scoped to page 15 only.** The D-222 test is re-frozen through its test author: the package/`entries`/split/EMAIL/O1cb parts are removed, and the page-15 section and figure parts are kept, with values read from the record.

## D-226 P6.15m m4 re-frozen to page-15 scope (2026-10-10; coordinator, from the m4 test author; implements D-225, supersedes D-222)

- **Test files.** `reproductions/15_openvt_checkerboard_page.jl` (8499f953…) replaces `15_openvt_entries.jl`, which is removed together with its frozen.toml entry.
- **What it pins.**
  - **The page section.** A "Potts.jl (checkerboard)" characterisation section on page 15, after Deviations, stating that it is not part of the submission.
    - Every number comes from the latest final checkerboard record: T_lambda2, T_seq, T_seq_p1b, z, z_p1b, cycle, α, colours_chain == colours_monolayer, "N of 102" and the deviations.
    - It carries the cause text (thinning, claim, D-008, D-220, "not a bug") and the ΔH brute-force evidence.
    - Figure slots fig2, fig3 and fig9 sit directly after the Potts.jl ones, each rendered by a `plot_*.jl` script in the record.
    - It contains no submission wording, tokens, colour, Q27 or Q28.
  - **The submission package is untouched.** PottsModels defines no `OPENVT_CHECKERBOARD_TOKEN`, no `OPENVT_ENTRIES` and no `entries` keyword, and the default and email builds contain nothing about the checkerboard.
- **ΔH figures go into the record.** The runner writes `meta [dH_check] copies/mismatches`, which the test pins once present, so the 16,605 / 0 figures are read from the record like every other number.

## D-217 P6.15l: tests frozen for the email split, G conformance and the Q25 wording (2026-10-10; coordinator, from the P6.15l test author; implements D-213, D-215)

- **New test:** `reproductions/15_openvt_d213.jl` (de05b7a5…).
- **Re-frozen:** `reproductions/15_openvt_package.jl` (04f892a0…; supersedes the D-212 hash). Its D-215 amendments are listed in its header block.

**Email split.** The call is `openvt_submission_package(out; split = :email, release_tag = PottsModels.OPENVT_BULK_RELEASE_TAG)`.
- **Output.** It writes exactly `core.zip` (≤ 20,000,000 B), `bulk/` and `EMAIL.md`, and returns `core_bytes` and `bulk_bytes`.
- **bulk/.** Flat: the O1 zips per case, the O2 zip and the O1 manifest CSV, so cases + 2 files, each < 2,000,000,000 B, as byte copies of the unsplit build.
- **core.zip.** Holds every other file exactly once, under `implementations/<token>/` and `results/<token>/`. Its README links each bulk file by name, sha256 and its release-download URL for `release_tag`. Changing the tag changes only the README and `EMAIL.md`.
- **Determinism and refusals.** Builds are deterministic. A non-empty outdir, a missing bulk directory or any other `split` raises `ArgumentError`. The unsplit default is unchanged.
- **`EMAIL.md`.** Plain text with:
  - what is attached and what is linked;
  - the units (R; a cycle is 775 MCS);
  - Q15 and Q26 (never Q25);
  - the FAIL row ids;
  - the D-215 item 8 notes.

  It contains no addresses, names, hosts, local paths or "sent"/contact wording.
- **Prototype sizes** (from the test author's stub): core.zip 13,451,156 B; bulk/ 338,214,282 B in 6 files, the largest the 115 MB case (e) O1 zip.

**G conformance (D-215).**
- O1 `x,y,i,n,g` with g == (i == 0).
- Measurement headers use `R`.
- O2 is one zip, `<token>_5T_MonolayerGrowth_1000_Data.zip`, with k = 0…99 (member k = F5 run k + 1).
- O5 names: `<token>_beta_<β>_gamma_<γ>_<MCS>MCS.csv`.
- O1 zip stems: (b) `_No_CI_stochastic`, (f) `_No_CI_deterministic`, (e) `_beta0.8_gamma0.0`, (a) `_beta0.0_gamma0.0`. Members sit at `<stem>/s<seed>/potts_<case>_s<seed>_<MCS:06d>.csv`.
- Table 1 is a CSV, `<token>_table1.csv`.
- The token comes from one constant.

**Post-processing record.** A new `data/15/o1g-<date>/` (item P6.15l, source o1-2026-10-09) holds the rewritten O1 and O2 manifests and `archives.tsv`. The O1 bytes grow by exactly 2·(rows + 1). There is no re-run. The old P6.15j record's checks are unchanged.

**Q25 wording.** The sentence "M is followed (actual area); the released TST model divides on target area" appears with no question next to it. "Q25" appears nowhere. The division-trigger rows (V1, V3b, V4.2, V4.3, V4.5, C13) have status "not asked (maintainer ruling: M over TST)".

**Q19, Q20 and Q21 closed (re-freeze, same day).** The spec owner closed Q19, Q20 and Q21 as not asked under D-213 (spec 15 §7 at da81b245); Q25 was closed earlier. `15_openvt_d213.jl` is re-frozen (b4ac5a91…):
- **Banned.** Any "Q19", "Q20", "Q21" or "Q25" outside dated change-log rows fails the test.
- **TST rows** keep the status "not asked (maintainer ruling: M over TST)".
- **Other rows** that cited Q20 or Q21 (V2.1.1x, F3.4, C17) need "not asked (M over the framework's code)" or the TST prefix.
- **Still allowed:** Q15, Q17, Q23, Q24 and Q26, each followed by "our open question list".

## D-219 OpenVT: Q28 dropped; faithfulness to M is the bar (2026-10-10; maintainer: "we have no control over how the other frameworks conduct their benchmarks, but we can be sure that weve done a good job so far being faithful to the manuscript. thats all i need. q28 is pointless"; amends D-215)

- **Q28 is withdrawn.** It asked which compiler the consortium's metrics.cpp numbers came from.
  - EMAIL.md carries no compiler heads-up.
  - The READMEs keep one neutral provenance line: our measurements were produced with metrics.cpp built with GCC 13 on Linux.
- **Standing rule.** We do not raise questions or suggestions about how other frameworks run their benchmarks. Their departures are recorded in our deviation tables only where they bear on comparing against us. Our bar is faithfulness to M.

## D-227 P6.15m final review rulings (2026-10-10; coordinator, from the final adversarial review; under D-221, D-224, D-226)

1. **Case (a)'s remainder is underpowered.** Case (a) had n = 10 per arm (crit 8.86), and its c64 remainders (lost z −3.09, t_stop z −4.55) would be beyond the spread at higher n. Case (a) is where D-220 saw an update-order remainder. **Ruling:** re-run (a) at n = 30 per arm, both stock and c64, with fresh seeds, then relabel by the D-221 rule. For (b) and (f), the page and the deviation text state the detection limit: a remainder is "not resolved" below about 4.66·se, not "absent".
2. **c64 colour mismatch, disclosed.** The c64 arm calibrates on a 98-colour chain but runs 64 colours on the monolayer. This doesn't affect the thinning attribution (contrast z 4.95–137). It does confound the remainder on time metrics (a T_c64 bias of about 3.5 MCS would explain the t_stop(a) remainder). The page and the record state "98 on the chain, 64 on the monolayer" and this caveat.
   - **Wording fix:** T = 219 is the net of thinning and update order on the chain. T_c64 = 127 < 156 shows a sweep-order speed-up.
3. **"Not a bug" scope.** The page says the ΔH check ran on the CPU colour loop the GPU kernels share, and that GPU equivalence rests on the chain replays matching the GPU runs.
4. **`cb_check` coverage.** It extends to every checkerboard number outside the section: the Fig 2 caption, the 1095-MCS cycle mentions and the Table S5 line. It also checks the deviation table's row count.
5. **Provenance.** `[ablation]` records the runner sha256 per stage, and `[dH_check]` records check_dH.jl's sha256.
6. **Colour guard.** The colour assertion reads the cache's own colours, not `colors(lattice, 2)`.

## D-228 CorePotts: dispatch callbacks through an unrolled tuple fold (2026-10-11; coordinator, from the fix session and its §7.3 review; found in P6.15m m3)

- **Bug.** On the host path, a CallbackSet of two differently typed DiscreteCallbacks combined with `saveat` corrupted the GC heap under Julia 1.12.6. It crashed in `gc_mark_obj8` during the `_snapshot` deepcopy in `_save!`. The cause was a `for cb in integ.callbacks` loop that carried a Union of the callback types.
- **Not memory unsafety in our code:**
  - one callback doing the same work never crashes (200 solves);
  - `--check-bounds=yes` still crashes;
  - the host path has no unsafe or pointer code.

  This is a miscompile, not yet reduced to an upstream reproducer.
- **Fix.** `_each(f, t)` unrolls over a tuple of any length with `ntuple(@inline(i -> …), Val(N))`, with no recursion. It is used at the four callback sites (initialize, the per-MCS check, finalize, reinit!/checkpoint).
  - `_run_mcs!` stays on `Base.afoldl`. Moving it to `_each` cost +3.7% on graner_glazier_72.
  - `Phases` now rejects an MCS order of more than 31 entries, afoldl's unroll limit.
- **Tests.**
  - 33 distinct callback types with saveat, on both algorithms: no non-concrete callback type in the compiled code, 0 allocations, and each callback fires once. An afoldl negative control does allocate.
  - The PottsModels m3 reproducer smoke test.
  - Phases accepts 31 entries and rejects 32.
- **Checks** (PC, edc70e69):
  - all suites pass (PottsModels 38207 pass, 0 fail) and gate.jl shows 0 allocations;
  - the A/B against mb22 on a fresh worktree passes, all cases within 0.996–1.006 (graner_glazier_72 0.9958 / 0.9999).

## D-229 OpenVT F1: the Potts.jl panel reframed to the other panels' framing (2026-10-12; maintainer, relayed by the peer session "Potts.jl models and publications"; amends D-175 and D-185 for the F1 window and frame; P6.15n)

- **Ruling (maintainer, relayed).** "compare our closeup image with the other frameworks. i feel like our cells dont occupy the image the same way the other ones do", then "yes, update the existing release before i send it". This is the ruling the f1-f4 record README said a change to the D-175 window needed.
- **Problem.** In the 9 Oct draft composite, the other nine closeups are about 65–75 % tissue, with the rim running from the top edge to the right edge. Ours (the D-175 block at (976, 974), centred where the 45° ray leaves the colony) was 56.3 % tissue (1792 medium sites), with the rim running corner to corner. It also had a white margin of about 20 px and no frame; the others have a thin grey frame.
- **Window.**
  - Same size (64 × 64) and same state: case (a) run 1, seed 15701, at MCS 11600 with N = 10001, rerun on the PC by `run_f1_reframe.jl`. The rerun matched the record, and the D-175 block matched site for site.
  - The centre moves inward along the same ray in 0.5-site steps. The step kept is the one nearest 70 % tissue among those with 65–75 % tissue and the top-to-right rim (top row and right column hold both tissue and medium; left column and bottom row no medium).
  - Chosen: s = 7 sites, offset **(971, 969)**, **69.7 % tissue**, 53 cells, 1242 medium sites. Every candidate (s = 0…30) is in `window_candidates.tsv`.
  - The rule is applied in the record, not in `openvt_f1_figure`, whose default stays rim-centred as the frozen test describes. The panel is rendered from the stored block.
- **Frame.** `openvt_f1_figure` drops the outer white margin, so the lattice fills the image edge to edge, and draws a thin grey frame (1 px at 10 px/mm, RGB(153,153,153)) as Axis spines. Colours and boundaries are unchanged (D-185). The frozen F1/F4 test passes (139/139).
- **Record.** It is an amendment to `data/15/f1-f4-2026-10-08/` (the D-146 record), so the package keeps one P6.15h record. The D-175 block, its cells and its three figures are kept with the suffix `_d175`.
- **Package and release.** `core.zip` is rebuilt so that `results/Potts.jl/closeup.png` is the new panel, with the README's F1 rows describing the new window. The bulk assets are unchanged. Replacing the asset on the 12 Oct release needs the maintainer's OK at that moment.
- **Outcome (2026-10-12).** GitHub refused the asset swap because the 12 Oct release is immutable ("Cannot delete asset from an immutable release"), and nothing on it changed. With the maintainer's OK, the new core (sha256 `c12a756b…b050`, 13,464,338 B) and the same six bulk files (unchanged sha256s) were published as `openvt-monolayer-submission-2026-10-12b` on a961e5a8, marked Latest, with the updated body. The downloaded core's sha256 matches. Releases on this repository are immutable once published, so any change means a new release.

## D-230 Foam: rulings on the non-F1 failures, the V18 window, and an amendment to the FULL record's deviations (2026-10-13; coordinator, from the 04 spec owner's spec §5.3; under D-154, D-203, D-210)

- **Spec.** `04_foam.md` §5.3, "Rulings on the non-F1 failures", sorts every failing row that isn't F1 itself:
  - V14c, V7i/ii, V20 and V13b depend on F1.
  - V3b, V4, V5b, V9 and V7iii are tied to A-1/F1 (the calibration cliff). V9 also depends on A-12.
  - V6b, V2ii and V10a/V11b are genuine or provisional deviations.
  The upshot: foam is blocked on F1, and D-210's hold on runs stands. The §5.3 diagnostics (R-kb1, R-kb2, R-v2 and the optional V6b one, about 13 CPU-h) stay held unless the maintainer lifts the hold for them.
- **V18 (coordinator ruling).** One avalanche is one φ̂ falling leg (zigzag, h = 0.001); the band stays < 0.5.
  - **Basis.** The paper defines an avalanche by a stress or energy drop, not by a 100-MCS window. It also equates time with strain (04b p.5824), so a strain-based window meets D-203's condition that V18 changes only "if the paper defines that window by strain".
  - **What gets reported.** The frozen test keeps its pre-registered window verdict. The page reports both verdicts side by side, the φ̂-leg one labelled post hoc.
  - **Data.** It comes from the post-F1 FULL run. No standalone run is made (about 60 CPU-h).
- **Record amendment.** The FULL record `data/04/full-2026-10-09/` stays as written, and the frozen test reads its `deviations.tsv`. `deviations_amended.tsv` corrects two rows, and page 04 reads it when present.
  - **V6b, suspected cause:** "T = 0 loop ≈ 35× flatter than the paper's (V3b effect, A-1); at T = 15 our loop is drive-driven and per-period noise is several times below the paper's". Author question: not an author question. The old cause, "T unscaled while γ scaled by κ", was wrong: leaving T unscaled is the paper's protocol, and V6a and V6c pass with it.
  - **V14c, suspected cause:** "pinning (F1): N̄ rises with β in every foam; no L-rescale basis in the paper". Author question: asked (F1).

## D-231 P6.5a tests frozen: R6 cell references, D-066 liveness, claim widening (2026-10-13; coordinator, from the P6.5a test author; under D-058, D-065, D-066, D-075, D-209)

- **Frozen.** `lib/PottsModels/test/acceptance/p6_5a_cell_refs.jl` (sha256 `f621ba92…5d42`). Its header states the API.
  - **Declaring.** `@variables partner(cell)::CellRef` (a new DSL name), stored as an integer column. Daughters copy it, updates write it, and it compares with `id`.
  - **Sources.** `sibling(k)`, `sibling(c, k)`, `root(cluster)`, and the fold domains `members(cluster[, k])` over alive members.
  - **Dereferencing.** `x[ref]`, `kind[ref]`, `volume[ref]`, `birth[ref]`, `alive(ref)`, and chains. A dead referent or 0 reads as the medium (cell variables at their declared defaults).
  - **Liveness (D-066).** `alive` ≡ volume > 0. `birth` is a serial in `u.cell.birth::Vector{Int32}` that survives checkpoints. A reused slot never gets a dead cell's serial. References to dead cells are reset to 0 in the event MCS's lifecycle plan, before any id is allocated.
  - **Claims.** Every cell a copy's sweep functions reach through a reference (each hop of a chain) is in `f.reads ∪ f.claims`.
- **Design choices (the test author's, from precedent; coordinator-confirmed).**
  1. An `@energy` may read only static values through a reference: cell variables, `kind`, `birth`, `alive`. A copy-varying read (`volume[partner]`) in an energy is refused with D-209's ArgumentError. Drives and constraints may read it.
  2. ΔH reads referents in the pre-copy state. When a copy kills a referent, the self-check's killing credit adds the change of every alive reader, on top of the dead cell's own energy (D-066 item 5, "exact self-check credits").
  3. `partner` is a user variable, not a built-in.
  4. `sibling`, `members` and `root` are pinned in cell scope only. A model that reads references only outside the sweep keeps `has_reads(f) == false`, with no extra claims (D-058).
- **Statistical protocol (D-065 Q7), pre-registered.**
  - **Fixture.** Two separated cells with `partner = [2, 1]` and the drive κ(1 ∓ 2(V − V_partner)), κ = 6, T = 24.
  - **Statistic.** Per replicate, the mean of (V₁ − V₂)² over MCS 50–400.
  - **Per-push test.** 32 replicates per arm, Welch t, |t| ≤ 3.89 (α = 1e-4) for Checkerboard against Sequential and for a seed-null arm. The stripped-claims negative control must exceed it.
  - **FULL tier.** Exact claims still leave CheckerboardCPM a −2.4 % ± 0.5 % bias on this fixture, so the FULL tier tests a margin instead: 200 × 1000 MCS, and the 99.9 % interval of the relative difference must lie within ±6 %. Calibration on a hand-installed widening gave [−4.1, −0.8] % against [+14.7, +18.0] % for the control.
  - **Device.** The checkerboard on the device against the CPU sequential sample.
- **Scope.** `centroid(c, k)`, `separation` and `minimum_image` (D-075, api-synthesis §6.4) are not in this freeze. They go to P6.5a2 with their own tests.
- **Re-frozen the same day (sha256 `ec8c6e94…9351`).** Two claim-set assertions in testset 5 had their expected values swapped. With `partner = [2, 1, 0]`, a copy with old = 0 and new = 1 reads `partner[1] = 2`, so the claim is 2, not 1; likewise new = 2 claims 1. The implementer reported this instead of working around it, and the test author's own calibration stub, `reads = (partner[old], partner[new])`, gives the corrected values. Nothing else changed.
- **Left open (unpinned).** D-066's output mapping to `birth` (SII ids, `cluster`, plots, PIFF), `with_capacity`, a daughter that receives no site, `sibling(k)` with several alive members of kind k, and the raw value of a reference to a dead cell.

## D-232 CI: device-only GPU step, sharded PottsModels, parallel suites (2026-10-13; coordinator, targets agreed with the spec owner under the maintainer's "CI speed" focus; amends D-157's CI layout)

Amended by D-336 (item a): `test/shared/device_only.jl` and `POTTS_DEVICE_ONLY` are gone. `GROUP=GPU` runs the device-tagged items (`:device`, `:gpu`, `:gpu_only`, `:device_scan`) of each package, chosen by the groups of `test_groups.toml`.

- **Target.** At most 45 min per push, with no test removed from per-push CI. No scheduled tier: the per-file ranking showed the cost is flat (114 PottsModels files, 35 min, largest 1.6 min), so nothing moved.
- **(a) Device-only GPU step.** `test/shared/device_only.jl` includes the CorePotts and Potts suites through `include(mapexpr, path)`.
  - It drops only top-level `@testset`s that name no device symbol (PottsDevices, AMDGPU, Metal, a backend, `on_device`, `device_backend`, …), all of which the CPU steps run in full.
  - It keeps every definition and every device testset. The device files (`gpu.jl`, `device_ir.jl`, `transfer_counts.jl`, the IR scan, `device_coverage.jl`, and all they include) run unfiltered. Module bodies are left alone.
  - `POTTS_DEVICE_ONLY=false` restores the old step, and `POTTS_DEVICE_ONLY_LOG` logs each decision.
  - **Check (PC, ROCm).** The old full GPU step and the device-only step compiled the same kernel sets: 125 CorePotts and 381 Potts signatures, identical after normalising generated names and hashes.
  - **Effect.** 263 CPU testsets are no longer duplicated in the GPU step, and 232 testset summaries remain (510 before). The IR coverage check still passes.
- **(b) Parallel suites.** `.github/ci/parallel.sh` runs six processes, each pinned to its own physical-core pair plus its SMT siblings, with no overlap, on 0-11/16-27. 12-15/28-31 stay free for benchmarks.
  - The processes: PottsModels in three shards (`POTTSMODELS_SHARD=k/3`, -t 4), the GPU step, Potts, and CorePotts then MakiePotts.
  - Each log is printed in a group with its wall time and exit code, and any failure fails the step.
  - The workspace and every test project are precompiled once beforehand, so the processes only read the depot cache.
  - The benchmark-tooling tests (the A/B harness times runs) run alone after the parallel step.
  - **Shards.** Files are dealt longest-first by `lib/PottsModels/test/shard_weights.toml` (measured per-file times). Shard 1 also runs the model checks and Aqua.
  - **Shard isolation.** Each shard first loads the definitions (top-level testsets dropped) of every earlier file it does not run, plus the shared `akeeb_metrics.jl`, which restores the single-process globals.
- **Trials (PC, forward and reverse file order).**
  - Wall time 22.5 min for the parallel block. The GPU step is the longest at 22 min; the shards take 17 min each, Potts 13.5 and CorePotts+MakiePotts 7.
  - Two order-dependent failures surfaced and were fixed:
    - **Guardrail.** With Makie already loaded, the guardrail checks `PottsModelsMakieExt`, which imported non-public `Makie.automatic`; the extension no longer uses it.
    - **Reverse order.** `papers.jl` relies on `akeeb_metrics` from `mechanisms.jl`, now preloaded.
  - No other failure in either order.

## D-233 `@convert` is a per-MCS independent-decision pass, device-capable (2026-10-13; maintainer-directed; spec 14 §2.5, §9 ruling; paper over code; amends the R8 sketch, P6.5b scope; under D-066, D-089, D-156)
- **Semantics.** Each candidate site decides independently from the start-of-pass state, with p evaluated once per MCS per cluster. The 14a code's sequential, re-evaluated form is a recorded variant.
- **Implementation.** Generated KA kernels, one implementation for CPU and GPU, with no host round trip per MCS:
  - (a) a decide kernel with counter-addressed draws (key, mcs, site, a dedicated conversion stream), counting conversions per cluster with atomics;
  - (b) allocation for clusters with conversions and no target member: reset dead references first (D-066 item 5(b)), then allocate lowest-first through the device division planner (D-089, lifecycle_device.jl);
  - (c) a paint kernel through the shared ownership-delta routine in device form, with atomic tracker updates (volume, surface, moments, contacts).
  - `created` marks the birthing conversion. The block is named so `@extend` can replace it (14c).
- **Gate.** At most 5 % on non-convert models in the A/B, and zero cost when no `@convert` is declared. Test-first per AUTONOMY §7.
- **Tests frozen (P6.5b; spec-checked by the spec 14 owner).** `acceptance/p6_5b_convert.jl` (sha256 `09016687…b48c`) and `acceptance/p6_5b_ownership.jl` (`61350592…fe0f`):
  - **Block form:** `@convert name clusters(k) begin from/to/at/p; transfer(x, from => to, per_site); compound writes end`. Defaults: `from = sibling(k)` of the domain kind, `at` = all of `from`'s sites, `p = 1`. `to = sibling(k)` allocates implicitly on the first conversion (lowest free slot, gen + 1, next birth serial, declared defaults); `| Fresh(k)` is equivalent.
  - **Decisions:** p per candidate from the start-of-pass state, clamped to [0, 1]; a site converts iff u < p, with the draw address pinned (stream `"Potts.convert.<name>"`, (mcs, site), word 1), so results do not depend on threads or algorithm.
  - **Bookkeeping:** `transfer` once per entity (target volume conserved), `created` true on exactly one conversion, reference reset before allocation, exact tracker recount and ΔH.
  - **Schedule:** each pass is a named `@schedule` phase, by default just before `lifecycle`; bad names are an ArgumentError; the fingerprint covers the pass and its placement; `@extend` replaces a pass by name.
  - **Cost:** a convert-free model keeps its pinned fingerprint; 0 B warm on CPU; on the device 0 syncs, 0 transfers, 0 B per MCS including the allocating MCS (supersedes D-075's round-trip allowance for `@convert`); CPU vs device Float32 bitwise on an exact-binary fixture.
  - **E1:** kind-conditional expression defaults, evaluated per slot at init and for `@convert`-allocated slots only; division daughters copy the parent (D-066).
  - **Ownership routine:** priority orders application within a round, the schedule orders rounds; default convert before divide; `clear_on_ownership_change` at every site whose owner changes; `@on_copy` never fires from the lifecycle; remove beats divide.
  - **A-17:** a member's transition is no longer lost when its cluster divides in the same MCS, via a public `CorePotts.transitioning(EVENT_DIVIDE | EVENT_DIVIDE_CLUSTER)`.
- **Rulings on the test author's choices (spec owner confirmed).**
  1. `budget` is deferred to a later row; if needed, the order-free form is a cap by draw rank (lowest u first).
  2. "remove > convert" holds only within a round: a lifecycle removal after the convert pass can still lose sites to it. Open until `@retire` (P6.4c/P6.11).
  3. Per-conversion compound writes stay alongside `transfer` (the sum is order-free).
  4. Implicit allocation for `to = sibling(k)`; `Fresh` kept as a redundant spelling.
  5. Expression defaults are re-evaluated only at init and for `@convert` slots (D-066).
  6. A dead `to` referent reads kind-0 defaults; a NaN p converts nothing because `u < NaN` is false (`clamp` keeps NaN). The decision line carries a comment so it is never rewritten as `!(u >= p)`; the E4 debug report counts NaN p per pass.
  7. Zero round trips per MCS on the device (stricter than D-075).
  8. The draw address is part of the contract.
  9. `CorePotts.transitioning` is public; candidates are restricted to `from`'s sites even when `at` selects others; `at` replaces api-synthesis's `sites`.
- **Re-frozen the same day (`p6_5b_convert.jl`, sha256 `682d9477…347b`; maintainer OK).** Testset 1 checked `isdefined` for `P65bFortuna` and `P65bFortunaFresh`, which the file defines only in section 12, so those two assertions failed for any implementation (the implementer reported it). Both checks moved to section 12's first assertion, after the definitions. Nothing else changed.
- **Left open (unpinned).** `budget`, gate/`when`, order, `Every(n)`, convert-to-medium, remove > convert across rounds, and `@convert` in a model that reads `pieces`/`largest_piece` (a compile error today: the pass does not maintain the pieces trackers).
- **Review note (2026-10-14; adversarial reviews of P6.5a and P6.5b, coordinator-relayed).**
  - *Thread independence, narrowed (N3; under performance over exactness).* The decisions (which sites convert, which slots are allocated) do not depend on threads or algorithm. The sums that `transfer` and the compound writes accumulate with Float atomics are bitwise thread-independent only when every increment is exactly representable (the frozen fixtures' are); otherwise they agree to rounding. No ordered reduction is paid for.
  - *Allocation (N6).* Allocation runs in its own single-item kernel with the device division planner's rule (lowest free slot first, a slot that is the cluster id of a live cell is held), not through the planner itself. p is evaluated per candidate site from the start-of-pass state, which equals the "once per MCS per cluster" wording above when p reads only cell quantities.
  - *A-17 order (N8).* A transitioning division now applies the `kind` hook before `divide!`/`cluster_divide!`, so a direct CorePotts user's division rules see the new kind. Only a cell that both transitions and divides in one MCS is affected, which no event could express before A-17.
  - *Resolved.* P6.5a: an `ifelse` with a reference in one branch requires a cell index in the other (a site index was dereferenced as a slot). P6.5b: S1, the Int32 moment scratch is bounded (an entity too large is skipped and counted); S2, deferred allocations and skipped entities are reported once per solve; S3, a compound write's cell must be a reference and `_atomic_add!` checks its bound; S4, a transfer or write may not read a variable the same pass transfers or writes (compile error); S5, `transitioning` is a plain bit operation in kernels and is validated on the host by both planners.

## D-234 Jiang 2005 J3: Rb → E2F as drawn, provisional default reversed (2026-10-13; coordinator call, from the spec 06 §8b reverse-engineering plan; maintainer's reverse-engineering-first direction; amends the J3 provisional default of the 2026-10-06 policy)
- **Finding (06 §8b, A4).** With the top tier on (GSK3b, TGFb, SCF on: the paper's stated initial condition), the Fig 2 logic turns E2F on, and so lets the first cell proliferate, only with Rb → E2F as drawn. The provisional inhibitory form arrests the first cell at once.
- **Ruling.** Implement Rb → E2F as drawn. J3 is no longer a gate for P6.11. It becomes a confirm-question ("we inferred X from Y, please confirm"), and screen S1 confirms it.
- **Also pinned by arithmetic in §8b (recorded, not re-ruled here):**
  - lattice about 300³ at about 4.4 µm per voxel;
  - J2 takes the text branch;
  - J4 is OR (necrosis lactate-driven);
  - J7 is an implicit solve with the rates inside it;
  - J1 does not gate (about 4 % on necrosis onset).
- **Screens.** S1–S6, about 90 CPU-h, run on the PC after the P6.11 build. Each is registered as its own D-entry before it runs. The main risk is S3: one ECM factor f must hit both Fig 7 numbers.
- **Changed.** The `G1SNetwork` sketch default in api-synthesis, the P6.11 row in ROADMAP, and the (gitignored) open question list.

## D-235 Bauer 2007/2009 B2 resolved by reverse engineering: 0.554 µm/px, 300 × 192 square, Moore-8 (2026-10-13; coordinator, from the specs 05/07 §8b plans; maintainer's reverse-engineering-first direction; replaces the provisional 0.55 µm/px of the 2026-10-06 policy)
- **Values.** p ≈ 0.554 µm/px on a 300 × 192 square lattice (166 × 106 µm), with Moore-8 copy proposals. Five independent lines of evidence (05/07 §8b):
  - the Fig 1C background ≈ S/299;
  - the 82.8/52.9 axis ticks are half the 165.6 × 105.8 µm domain;
  - the 1.1/2.2/7.2 µm features are 2/4/13 px;
  - the 2007 Fig 5 distances of 8.9/26.6 µm are 16/48 px only for p ∈ [0.553, 0.555];
  - horizontal and vertical bundle thicknesses are equal (ratio 0.997).

  Reading "second nearest" as diagonals only would split cells. Table 2's 16.0 µm/h is the mean of the Fig 1A points, so there is no conflict.
- **P6.8 design consequence.** The 2007 Fig 4c VEGF profile is intact after 16.6 d without a source, which real D and λ at 1 h per MCS would empty within hours. So the PDE advanced far less than 1 h per MCS, and uptake was probably per cell rather than per site. P6.8 keeps both choices configurable. One screen (PDE stepping × uptake; its first, PDE-only stage takes seconds) decides.
- **Also read from the figures:**
  - degraded matrix becomes fluid;
  - a fixed matrix/fluid layer lies under the cells (Fig 7B);
  - the tip is a fixed identity, not re-picked as the leading cell (Fig 7C);
  - the 2007 tissue cells are 24 squares of 16–17 px.
- **Screens.** All 2D, 10–12 replicates each, about 45 min in total, each with a pre-registered rule and its own D-entry before it runs:
  - adhesion/BFS neighbour order;
  - PDE stepping × uptake;
  - recruitment trigger and new-cell size (fitted to the 2 h/4 h/14 h counts, Fig 5 held out);
  - degradation site choice and the 2007 rate;
  - the 2007 proliferation rule;
  - chemotaxis on gain only vs gain − loss.

  They run on the PC once P6.8 and P6.9 exist.
- **B2** is no longer a gate. It becomes a confirm-question.

## D-236 Foam: the D-210 hold lifted for one pre-registered Eq 2 screen (2026-10-13; maintainer: "yes, lift the hold and run the screen on this chat"; spec 04 §5.4; under D-203, D-205, D-210)
- **Scope.** One screen, run by the spec chat on PC cores 12-15/28-31, in its own clone at 05ed9bae. The D-210 hold stays for everything else.
- **Readings.**
  - R0, literal absolute x: excluded on paper. With the paper's own γ₀ and β, its x-dependent wall tension is far above J.
  - R1, force on walls (current): already scanned in D-205.
  - R2, force on bubble centroids: ΔH = −Σ_{new,old} κ_b·β·(Y_c − y_mid)·ΔX_c. A script-local model in `data/04/run_eq2_screen.jl`.
  - R3, R1 at T ∈ {0.5, 1.5}.
- **Design and rule.** As D-205: same foams, τ, β, seeds, caps, early stop, and the frozen `p64kb_analyse` applied unchanged per reading. Grids: R2 κ_D190·2^(i/2), i = 0…30; R3 i = −8:2:14.
- **Stage 2.** Only for a reading that passes: the boundary-shear Fig 3(c) check. R2's boundary analogue gets its own D-entry before any run.
- **Outcome.**
  - Pass: provisional Eq 2 form labelled as an inference; the src item goes to the coordinator; bulk FULL rerun.
  - No pass: the negative result is recorded and F1 stays the only route.
- **Record.** `data/04/eq2-screen-<date>/`.
- **Result (2026-10-13).** No reading passes stage 1: the frozen `p64kb_analyse` returns `pinning_cliff` for R2 (465 runs), R3 at T = 0.5 and R3 at T = 1.5 (180 runs each). Record `eq2-screen-2026-10-13`, runner `run_eq2_screen.jl` (sha256 `9405f7b9…`, as in its provenance).
  - Every reading has a drive threshold, about κ_b·β ≈ 0.01 for R3. Above it, t_first jumps from no yield to ≲ 2000 paper MCS within one κ_b step.
  - T = 1.5 softens the cliff and gives the paper's t(0.01)/t(0.05) ratio (11 vs 10.2), but both times are about 3.6× too fast.
  - So a β-proportional per-copy bias pins, whether on walls or on centroids, with T up to J/2. The negative result is recorded and F1 stays the only route (spec 04 §5.4).
- **Next: the higher-T screen (2026-10-13).** The maintainer approved it ("yes, run the higher-T screen"). It is R3 at T ∈ {3, 5} plus β = 0 thermal controls, 510 runs, pre-registered in spec 04 §5.5 (frozen before the run), with runner `run_eq2_screen.jl --only r3h` (sha256 `5767bd5b…`; the default still runs the §5.4 set). The record goes to `eq2-screen-hiT-2026-10-13`.
  - **Result (2026-10-13): no pass.** T = 3 fails `consistency` (both targets met at κ̂ ≈ 0.26, but β = 10⁻³ shows no T1s within 2¹⁶ paper MCS). T = 5 fails `off_target` (κ̂ = 0.10 and 0.18). The β = 0 controls had 0 of 15 yields at each T. Record `eq2-screen-hiT-2026-10-13`. Inference, not a ruling: the paper's bulk shear acted like an imposed deformation; F1 is re-sharpened; no further Eq 2 screens without new evidence. Foam stays provisional.
- **T1 neighbour relation checked (2026-10-13; spec 04 §5.6): ruled out.** In all 45 runs where VonNeumann(1) records no T1, the 20-site shell records no contact change at all. Where both detectors yield (30 runs), t_first agrees within 94 paper MCS, inside the 100-MCS window. The 20-site shell counts about 1.7× more events (flicker), which matters for A-15 only. F1 stands as sharpened in §5.5; no source change. Record `t1-nbhd-check-2026-10-13` (runner sha256 `11288c7d…`).

## D-237 RNG entities are 64-bit; generated cell draws are addressed by id and generation (2026-10-13; maintainer ruling, from the P6.0cd record-size review)
- **Gap.** `draw` folded the entity with `entity % UInt32`, and `cell_entity` packed `id << 8` into a `UInt32`. So site draws at index ≥ 2³² and cell draws at id ≥ 2²⁴ (the division-plane draw) silently reused the streams of smaller entities. Generated cell-scope `rand()` and the daughter rule draws were addressed by the raw cell id. INTERNALS §1.4 says cell draws include the generation, so the code did not match it.
- **Rule.**
  1. The entity is 64-bit. Its low word is the counter word. A nonzero high word is folded into the key as `k0 ⊻ hi·W1`, a bijection of `hi`. `hi = 0` leaves the key untouched, behind a branch that keeps the key schedule hoisted: an unconditional xor cost about 15 % per draw on the CPU. Every entity below 2³² draws bit-for-bit as before.
  2. `cell_entity(id, generation)` returns `UInt64` and equals the old value below 2²⁴ ids.
  3. Generated cell-scope draws use `cell_entity(c, generation[c])`. A daughter's rule draws use her generation, which both lifecycle paths increment before the rules run.
  4. `SequentialCPM` (with or without `skip_interior`) draws its target from one 32-bit word (`bounded`). Above 2³² mobile sites, some sites would never be proposed. `init` refuses such a lattice instead of wrapping: an `ArgumentError` pointing to `CheckerboardCPM`. This adds no hot-path code.
- **Consequences.**
  - Item 3 changes the generated code, fingerprint and seeded trajectory of every model with a cell-scope `rand()` or `randn()`. Two exported PottsModels have one:
    - `AkeebInvasion` (`rand()`);
    - `OpenVTReferenceMonolayer` (`randn` in `@before_mcs` and in its division rule, `openvt_reference.jl:56,63`).
  - The pins are re-frozen under this entry (list below).
  - The OpenVT records under `reproductions/data/15/` and the submission release were produced under the old addressing (see Reproducibility below).
  - Items 1 and 2 change no trajectory below the old limits.
  - The checkerboard claim word (2²⁴ sites per colour class) is the remaining P6.0cd limit.
  - Also noted for P6.0cd: the 32-bit multiply-shift `bounded(x, n)` is biased by up to n/2³². In the sequential target pick, at about 10⁹ mobile sites, some sites are proposed 5 times per 2³² draws and others 4, a 25 % relative difference. Below about 2²⁴ sites the bias stays under 2⁻⁸. A two-word draw for large `n` would remove it, at the cost of changing trajectories above the chosen threshold.
- **Re-frozen under this entry.** These pins were taken from the PC run of cf2da358 against base 2e08a3bd. The CorePotts and MakiePotts suites and frozen.jl passed.
  - **Akeeb fingerprints.** Float64 `0xc0529959e030d017 → 0x45083869c8f05911` in p6_0aq, p6_0ar, p6_0as, p6_0at, p6_0av, p6_0ax, p6_0c2, p6_0g, p6_0o and p6_0p. Integral-reader variant `0x3bd4b680b6f7cdec → 0x792d84f3cf847051` in p6_0au and p6_0t.
  - **p6_0o code hashes.** Akeeb Float64 and Float32 `fp`, `raw` and `canon`.
  - **p6_0bk2 IR hashes (GG 72², cubes 16³).** These are item 1's compare-and-select in `draw`. The semantics are unchanged (GG's recorded SequentialCPM trajectory in p6_4b1 still matches), and the A/B decides the cost.
  - **p6_4b1 `P64B1_SEQ_OPENVT`.** The fixture is `OpenVTReferenceMonolayer`, whose cell-scope `randn` (`@before_mcs`, division rule) now draws by generation.
  - **Not frozen: test/symbolic.jl "rand(): counter-based draws".** It compared cell draws between SequentialCPM and CheckerboardCPM for ids live in both runs. A reused id is a different cell, so it now compares only ids that also have the same generation, and asserts that at least one such cell exists.
- **Independent oracle (D-048).** test/symbolic.jl "rand(): cell draws are addressed by id and current generation (D-237)" runs on the host planner and on the device planner on the CPU backend. Single-site cells vanish, so some daughters take reused slots (generation 2) while their parents stay at generation 1.
  - The rule's stream is recovered from the parents alone.
  - Each daughter's draw must equal the CorePotts draw at `cell_entity(d, generation[d])`, and differ from the draw at `generation[d] - 1` and at the raw id.
  - Every live cell's `@after_mcs` draw must match its own `(id, generation)`.
  - So a regression to the pre-increment, parent or raw-id addressing fails this test, whatever the pins say. Negative control: with the codegen of f817dbba (raw ids), the test fails.
- **Reproducibility (maintainer ruling, 2026-10-14: merge as ruled and record the commit).**
  - Seeded `AkeebInvasion` and `OpenVTReferenceMonolayer` trajectories produced before this entry reproduce bit-for-bit only at a pre-D-237 commit. That includes the OpenVT submission data in `reproductions/data/15/` and release …-2026-10-12b. Their statistics are unaffected (D-029).
  - Old checkpoints of those models are refused, because their fingerprints changed.
  - The data/15 provenance READMEs name the last pre-D-237 commit on `monorepo`.
- **Also.** AUDIT A-25: the id overflow is resolved here. The 8-bit generation in `cell_entity` stays: a slot replays only if it is reused 256 times within one MCS.

## D-238 `p6_0v1_device_lifecycle.jl` re-frozen: ShearedFoam in the published-model list (2026-10-13; maintainer OK; follows the D-148, D-150 and D-153 re-freezes)
- **Why.** The foam batch exported `ShearedFoam` (feat/foam-src). The frozen check "every published model listed" (`Set(P60V1_PUBLISHED) == Set(keys(builders))`) then failed in CI run 38479760388, in both the CPU and GPU groups.
- **Change.** One builder entry: `ShearedFoam` on the 32² ordered foam (`sheared_foam_state`), with the operating point of the PottsModels smoke test (`ytop = 32`, `ymid = 16.5`, `γ0 = 2`, `T = 1`) and tspan (0, 8). It has no lifecycle, so it only joins the enumeration; no device or counter assertion runs on it. Nothing else changed. New sha256 `d58e6b1a…d576`.
- **Lesson.** A new published export needs this entry in the same change. The foam-src branch was tested before the export landed beside this check.

## D-239 Reproduction 09: V-PRE7's T = 40 rule re-targeted; page and test re-frozen; the "T = 40 keeps falling" deviation withdrawn (2026-10-13; maintainer OK (relayed by the spec owner, 2026-10-13): "Yes, re-freeze both"; from the 2026-10-13 paper audit; amends D-166; follows the D-148, D-150, D-153 and D-238 re-freezes)
- **Why.** The paper audit (`docs/design/research/paper-audit-2026-10-13.md`, 09) found that the old T = 40 reading, "plateaus at heterotypic ≈ 0.1", was a misread of a 110-dpi render. PRE Fig. 15(a) at 400 dpi: the T = 40 curve (solid squares) reads ≈ 0.20 at 300–500, ≈ 0.145 at 10³ and ≈ 0.16 at 2×10³, and **ends at 2×10³**; T = 10 reads ≈ 0.11 at 2×10³. So the old clause "F_dl > 0.07 at every save in [10³, 10⁴]" had no paper data past 2×10³ and did not separate regimes (our T = 10 and T = 20 also clear it).
- **New rule (spec 09 §9.1 V-PRE7).** T = 40: mean F_dl in [0.12, 0.18] at 10³ and at 2×10³, and mean F_dl(T = 40) − mean F_dl(T = 10) ≥ 0.01 at 2×10³; no T = 40 clause beyond 2×10³. The T = 0 rule (text-derived, p.2144), the order at 10³ and T = 80 are unchanged.
- **Record.** `data/09/vpre7-2026-10-07/` passes the new rule from its committed `timeseries.tsv`, with no new runs: 0.1624 at 10³, 0.1350 at 2×10³, and 0.0237 above T = 10 (0.1114) at 2×10³. Its `verdicts.tsv` T = 40 row was re-derived under the new rule (it was "min over [10³, 10⁴] = 0.0978", PASS); `scripts/collect.jl` now writes that row; the README carries a dated amendment. Nothing else in the record changed.
- **Test** `test/reproductions/09_cell_sorting.jl`. The header quotes the new rule; `p61h_verdicts` computes the band at 10³ and 2×10³ and the T = 10 gap; the record tier checks the re-derived row's three statistics to 4 digits. Smoke and the other three verdicts are unchanged; T = 80 stays `@test_broken`. No assertion was weakened beyond the spec's new target.
- **Page** `reproductions/09_cell_sorting.jl`. The T = 40 row and the pre-registered table carry the new rule; the T = 80 deviations row no longer claims that T = 40 keeps falling (the late T = 40 monolayer stays recorded); the Fig. 15 panel draws the band and the 400-dpi paper points; the text reads T = 10 and 20 ≈ 0.05 at 10⁴ and T = 15 ending near 10³; a changelog row. Recorded, not a verdict: our T = 40 falls 0.027 from 10³ to 2×10³ where the paper's rises ≈ 0.015.
- **New sha256:** test `b42033ee21d53770a9a59b6ea7d41c0d665ee939768b2369a932b0a74a3d7c83` (was `626e4f8a…`, D-166); page `b06622ef5f22aee0eee2b3f3e11d004716062c999dd687cf0d347f643666e498` (was `d116d02f…`, D-200).

## D-240 Reproduction 01: V-C4 and V-C5 CI targets re-centred to 0.40; N = 200² credited to the parameter files; tests and page re-frozen (2026-10-13; maintainer OK (relayed by the spec owner, 2026-10-13): "Yes, re-freeze both"; from the 2026-10-13 paper audit; amends D-153 and D-200; follows the D-148, D-150, D-153 and D-238 re-freezes)
- **Why.** The paper audit (01) read 01b Fig. 7 at 400 dpi as C ≈ 0.40 at J_cc = 40 with CI (our digitisation `01_merks_01b.jl`: 0.401), where the target was 0.3 ± 0.1, so a faithful run would sit on the band edge (ours passed at 0.378). Fig. 8 reads ≈ 0.40 at χ(c,M) = 500 with CI (digitised 0.396), where the target was 0.35.
- **New targets (spec 01 §5).** V-C4 (CI): ≈ 0.3 for J_cc ≤ 30, ≈ 0.35 at 35, **0.40 ± 0.1 at J_cc = 40**, ≈ 0.85 at 80. V-C5 (CI): **0.40 ± 0.1 at χ = 500**, ≈ 0.35 near 650–700, ≈ 0.30 at 10³, ≈ 0.2 at 5000. The binding points of the frozen FULL tier change only at J_cc = 40 (0.3 → 0.40) and χcM = 500 (0.35 → 0.40); every other value and every tolerance (± 0.1) is unchanged. No assertion was weakened beyond the spec's new target. The digitised 0.401 and 0.396 fall inside the new bands [0.30, 0.50] (they were outside the old J = 40 band only by 0.001 and inside the old χ = 500 band by 0.054).
- **Wording.** "N = 200² (01b Methods)" was wrong: 01b sets N to the number of lattice sites (p.11), and 200² is the lattice of its parameter files (Dataset S1). Corrected on the page (deviations row and Units) and in the page test's header and comment. The page test's attempts-row assertions are unchanged.
- **Record.** `data/01/full-2026-10-08/`: the two `verdicts.tsv` rows were re-derived from `replicates.tsv` with the amended `evaluate.jl` rule, with no new dynamics: 0.378 at J_cc = 40 and 0.399 at χcM = 500, both PASS as before, so 37 of 37 still pass. A dated README note.
- **Tests.** `test/reproductions/01_merks.jl`: the two values in the table header and in the FULL tier, plus a D-240 header note. `test/reproductions/01_merks_page.jl`: (d) re-applies the new values; in (a) the `[vc12_mcs0]` amendment's `frozen_test_sha256` is pinned to the D-200 file (`cf9a6b8b…`) and frozen.toml's entry must equal the file now (the record's provenance is not rewritten).
- **Page** `reproductions/01_merks.jl`: the two FULL rows, the Fig. 7 and Fig. 8 paper bands, the N = 200² wording and a changelog row.
- **New sha256:** `test/reproductions/01_merks.jl` `6cb7736304e692f20e67c688bb6203bcdad2597de5e0910d4f1e7189c9bc9a38` (was `cf9a6b8b…`, D-200); `test/reproductions/01_merks_page.jl` `d8998fa940f062e4025376c6fad08abe1ac7beac5063f69927e3f99497fd5f24` (was `fe3be096…`, D-200); page `97829e62cad8327cd0cc1bc44af305d9e60ac3fa2b365fc103240d864dafab15` (was `8cb40574…`, D-202).

## D-241 Akeeb page re-frozen: phenotype-point attribution and two swapped citations (2026-10-13; maintainer OK: "yes push it, and re-freeze the akeeb page too", relayed by the spec owner; from the paper audit; amends D-191's freeze)
- **Wording only.** The page (`reproductions/10_akeeb.jl`) called P1, P5 and P6 "phenotype points of the paper's Fig. 4". Fig. 4 gives no parameters. Only P4, the bulk point (−2, 15, 0.5), is a named paper point (p.11). P1 is the authors' sample run, and P5 and P6 are our on-grid choices. Reworded at the four places (the `remake` example, both video introductions and the scan note).
- **Citations.** In the parameter table, `J_LL` is X:57 and `J_FF` is X:55; the two were swapped.
- **Unchanged.** No target, verdict, value or code changed. New sha256 `ebd9f1a0…97a6`.

## D-242 Cheaper core merges: batched, scoped A/Bs and protected quiet windows (2026-10-14; maintainer-approved, relayed by the spec owner; amends D-171's per-item A/B and AUTONOMY §7.3.2)
- **Batch.** One paired A/B per batch of core items, against main, with the same 5 % gate. A failing batch is bisected within itself. First use: the queued quiet-machine CPU A/B compares b7aee166 against P6.5b's head 822838c7, so it covers P6.5a and P6.5b together. P6.5a's ROCm A/B passed (worst case 1.020), and P6.5b's CPU and ROCm A/Bs against P6.5a are recorded as well.
- **Scope.**
  - No device-code change (kernels, device structs, codegen of device functions): CPU A/B only.
  - Front-end or analysis-only change, with no change to the generated sweep code: no A/B, just the suites and CI.
  - A change confined to one feature's codegen path may use a short case set. Anything on the shared sweep or ownership path runs the full set.
- **Quiet windows.** While an A/B runs there are no research screens and no pushes. The coordinator announces when a window starts and ends; the spec chat checks the PC queue and asks before launching. On 2026-10-13 a concurrent screen pushed the controls to a 7.9 % drift and made P6.5a's first CPU A/B unreadable.
- **Not adopted.** A second machine for CI and screens was discussed but not approved.

## D-243 P6.5a2 tests frozen: named pairs (E2) and the reference geometry helpers (E7) (2026-10-14; coordinator, from the P6.5a2 test author; spec-checked by the spec owner; under D-031, D-032, D-048, D-066, D-231)

Amended by D-334: `Pairs` is removed. Named entries are written as entry lines, `J[k₁, k₂] = v` with an optional `J[kind, kind] = d` for the rest; a table is declared asymmetric with `[symmetric = false]` on its `kind, kind` line. The E2 fixtures of `cell_reference_helpers_tests.jl` use entry lines, with the same values and assertions.

Amended by D-330: drives may read `centroid(c, k)` and `separation(a, b)` of referenced cells, as the centroids before the copy, on every solver; energies, constraints and on-copy updates still refuse them.

- **Frozen.** `acceptance/p6_5a2_ref_helpers.jl`, sha256 `48b871f4…72b1` (re-frozen by the amendment below).
- **E2.** `J[kind, kind] = Pairs(default = d, (k1, k2) => v, …; symmetric = true)` lowers to the same matrix and the same `prob.p` as the written-out form, at no runtime cost. `remake` updates both sides of the diagonal. Misspelt kinds, a parameter used as a kind, duplicate pairs, and reversed pairs under symmetric fill are each refused with an ArgumentError.
- **E7.**
  - `centroid(c, k)` follows the `centroid(k)` convention: a circular mean on periodic axes, wrapped into [1, L+1).
  - `minimum_image(d, axis)` leaves closed axes unwrapped.
  - `separation(a, b)` returns a vector, embedded on hex lattices (the nearest image).
  - `cluster_integral(x)` sums `x` over the sites of the cluster's alive members. The integrand is in site scope, so `kind` and `volume` bind to each site's owner: for a two-member cluster, `cluster_integral(volume)` = V₁² + V₂².
  - Further pins:
    - Π_CN−N (14b Eq 10) built from the helpers;
    - a dead referent reads 0 and drops out of the sums;
    - after-MCS writes equal `@observed` and a σ-only oracle;
    - `minimum_image` in a drive and an energy cell term is bitwise equal to an explicit-`ifelse` twin;
    - refusals per helper (`centroid(c, k)` in energies until R7, D-032);
    - no reads or claims;
    - a device testset.
- **Rulings (spec owner).**
  - O1: the `cluster_integral` name is pinned now (14b needs it before P6.7b). The fold `sum(x for s in sites(cluster))` comes later as an equivalent spelling.
  - O2: the sign at d = ±L/2 is free; the magnitude is exactly L/2.
  - O4: a dead referent's centroid reads 0.0 (D-066).
  - O5: re-freeze at R7.
  - O7: lattice units only; 14c's physical scaling is a P6.5d note.
  - O8: no one-argument `centroid(c)`.
  - O6 and O9: as pinned.
- **Left open.**
  - |d| ≥ L (inputs are assumed within one period).
  - `separation` with a dead referent (guard with `alive(ref)`).
  - `minimum_image` on hex.
  - KindTable spellings, kind-class keys, and `Pairs` without a default.
  - E6 (docs, prose).
- **Amendment (2026-10-14, maintainer ruling; supersedes O1).** "Rename cluster_integral(x) before P6.5a2's implementer gets far. Make it a scope argument on the existing integral instead of a new name: integral(x; over = cluster). Plain integral(x) stays the cell sum. Keep the semantics D-243 already pins (site scope, so the two-member case gives V₁² + V₂² = 85; dead members drop out)."
  - The cluster section is re-frozen under that spelling with the same hand values. Re-frozen sha256 `1539aabf…2d64`.
  - New pins: plain `integral(x)` stays the cell sum; an unknown `over =` value is refused; `over = cluster` in a site-scope update is refused; a positive control shows cell-scope use builds.
  - Other sections are unchanged. The fold `sum(x for s in sites(cluster))` can still come later as the explicit form.
- **Fix (2026-10-14, user OK).** `p65a2_build_error` passed the operating-point function `op` to `PottsProblem` instead of `op(sys)`, as its own comment states, so the three positive controls (e5, the `over = cluster` control and section 8's `eok`) could never pass. The refusals were unaffected. One-line fix; re-frozen sha256 `65d781a8…84e2`.
- **Implementation rulings (2026-10-14, spec owner; items D-243 left open).**
  - `minimum_image` on a hexagonal lattice is refused; the message points to `separation`.
  - `separation(a, b)` gives 0 in every component when either referent is dead or 0, consistent with O4. The docstring shows the `alive(ref)` guard.
  - `Pairs` without `default`, and kind-class keys, are refused.
  - `centroid(c, k)` and `separation` are refused in copy-step code (energies, contacts, drives, constraints, `@on_copy`). They are allowed in every between-sweep site context: `@convert` `at`/`p`/writes, field equations, site `@after_mcs`/`@before_mcs`, `@boundary` masks and site `@observed`. 14b and 14c need them there.
  - Under `over = cluster`, bare cell variables (not only `volume`) rebind to each site's owner. A dead slot's cluster sum is 0. `integral(x; over = cluster)` marks the model as using compartments.
  - Every helper's axis and hex checks run in every context, with a backstop in lowering.
  - E6 user docs are delivered: `docs/src/manual/references.md`, plus rows in `parameters.md` and `variables.md`.
  - Generated code for models that don't use the helpers is unchanged (16/16 gate fingerprints), so there is no A/B (D-242).

## D-244 P6.5c tests frozen: initial-state vocabulary, predicate sources, MSD and Fürth fits (2026-10-14; coordinator, from the P6.5c test author; spec owner APPROVE; scope from `research/p6-5c-brief.md`; under D-048, D-231)
- **Frozen.**
  - `acceptance/p6_5c_initial_state.jl` (`1b0bb39e…bebae`);
  - `acceptance/p6_5c_predicate_source.jl` (`41200996…cb2`);
  - `acceptance/p6_5c_msd_furth.jl` (`70fb8218…c2c7`).
- **A (initial state).**
  - `Interior`, `Fill`, `Objects` and `Group` are exported; `set_column!` is public, not exported. There is no `Plane`, `Spheres` or `Rect`.
  - Strict-interior membership, checked against exact site-set oracles, with the closed rule as the negative control. Clipping and domain masks are pinned.
  - `Fill` reports and its split rule; in `Objects`, the first copy wins.
  - `Group` cluster columns; today's two-entry output stays byte-identical.
  - `set_column!` labels and Q-5 (read literally: a surviving cell from any layer without a value for a user column is an ArgumentError). `cluster` comes before user columns.
  - Fortuna geometry: R = 10 gives a strict ball of 4139, cytoplasm 3923 and nucleus 216; the closed-rule control gives 4169 and 3951. R = 15 gives 13997 and 13781. r₀ = 14.012856 gives 11512.
- **B (predicate source).**
  - Exact gating 1 − 0.5ⁿ, and diffusion bitwise equal to a 7-point oracle.
  - Negative controls; the Fortuna values; phase order.
  - Device bitwise equality with zero transfers.
  - Field-free fingerprint `0x60348d185b44bfb6`.
  - This part already passes on CPU and Metal; only the docs paragraph and a ROCm run are missing.
- **C (MSD and Fürth).**
  - `unwrap_track`, and `msd` by hand (overlapping windows).
  - Eq. 1 and Eq. 2 identities. The `:paper` fit is the default; `:lsq` is the alternative.
  - Limit cases; an OU + Brownian oracle at seed 14 (all 16 calibration seeds pass).
  - Shuffled control: a flat MSD within 1%, plus a miss on the `:lsq` targets (the brief's "P < 2" held on only 9 of 16 seeds).
  - S = 0 control: tight for `:lsq`; `:paper` must only come out below the S = 0.1 fit.
  - Ballistic `:paper` accepts either outcome.
- **Spec-owner change before freeze.** The docs regexes for the Plane recipe (any one-layer z-slab `Fill`) and for the equations.md predicate (any `kind[n] ==` inside an `any(… for n in …)`) are loosened. The table-row and `Objects(Interior(Sphere(` checks stay.
- **Dependency.** PottsModels gains LinearAlgebra (a stdlib).
- **Carried to P6.5d.** On the S = 0 synthetic, `:paper` reached |S| = 0.058, but Fortuna's headline is S = 0.02 (14a p.2809). The P6.5d tests must:
  - check S with both `:paper` and `:lsq`;
  - size the replicates so the S standard error is well below 0.02;
  - add a synthetic oracle at S = 0.02 on Fortuna's sampling.
- **Not tested.** Thread-count independence of layouts (host-side; determinism only).

## D-245 Birth serials kept only when read (P6.5a3) (2026-10-14; spec owner ruling of 2026-10-14, relayed by the coordinator; maintainer: "lets do the birth skip"; amends D-066 item 3's `birth` serials and the X1 rationale)
- **Readers.** A dividing (or converting) model keeps cell serials only when its compiled model reads them, decided at `mtkcompile` (`CompiledPottsSystem.uses_birth`):
  - bare `birth`, `birth[ref]`;
  - `sibling(k)`, `sibling(c, k)` (the lowest-birth rule, E5);
  - any `@convert` pass (its `from`/`to` default to `sibling(k)`).

  Every model expression is scanned, including `@observed`, division rules and planes, and initialization equations. `members` and `root` do not count: `members` folds in slot order and `root` is the cluster id. A doubtful case keeps the serials.
  - `sibling` always counts, which is conservative. Birth only breaks ties among several alive members of one kind, so a narrower rule (for example, a kind with at most one member per cluster) could be a later refinement.
- **Amends D-066 X1.** X1 kept monotone ids in their user-visible form, a `birth` "shown to users". That form is now available only when the model declares it (`@observed bth(cell) ~ birth` or any other reader).
- **Dropped.** Otherwise the state has no `birth` column and no `#next_birth` counter, so neither lifecycle planner runs the serial pass (`births = nothing`). Generated code and fingerprints are unchanged.
- **Post-run refusal.** On such a model, an expression read after the run that uses `birth` or `sibling` (`sol[birth]`, `getu`) is an `ArgumentError`: "model `<name>` never reads `birth`, so the birth column was not kept …; declare `@observed bth(cell) ~ birth` in the model to record it".
- **Old checkpoints.** `remake`/`reinit!` with a state that carries serials drops them. It warns once (`maxlog = 1`), with the same recipe, when serials were really assigned (`_serials_assigned`): a serial differs from 0 and its slot, or the counter is past the largest serial (serials issued to cells now gone). Otherwise the drop is silent, as it is for a counter without a column. The host copies go through the transfer helper `_to_host` (no raw transfer; no run counter exists at that point, so none is charged).
- **Why.** Performance over exactness: the pass cost the dividing models about 2.5–3 % CPU (PROGRESS 2026-10-14). An explicit opt-in is better than silently returning slot numbers for serials that were never kept.
- **Tests.** `test/birth_skip.jl` (not frozen). The frozen P6.5a/P6.5b files are unchanged and pass.

## D-246 Checkerboard claim priorities above 2²⁴ sites per colour: a keyed bijection of the colour index (2026-10-14; maintainer's P6.0cd request, coordinator to confirm the number)
- **Gap.** A claim priority is `(random word >> idbits) << idbits | j`, where `j` is the colour-local index. The index bits keep priorities unique, so no two committed copies write one cell. The random bits pick the winner of a conflict. With `idbits` index bits, 32 − idbits random bits are left, so the cache refused more than 2²⁴ sites per colour (8 random bits). That capped the lattice at s^N · 2²⁴ sites: 768³ in 3D at s = 3.
- **Rule.**
  1. Up to 2²⁴ sites per colour, nothing changes. Every existing run is bit-identical.
  2. Above, the priority is `fmix32(j ⊻ k)`, murmur3's finalizer, which is a bijection of `UInt32`. `k = draw(key, mcs, linear_index(colour start), STREAM_CLAIM_ORDER)[1]` changes every MCS and differs between colours.
     - A bijection keeps priorities unique with no index bits.
     - The single input that maps to 0 (`j = k`) takes the image of `j = 0`, which no proposal uses, so priorities are nonzero.
     - The key is drawn only for an accepted proposal in this regime: one extra Philox evaluation per accepted copy.
  3. More than 2³² − 1 sites in a colour is refused when the cache is built (an `ArgumentError`, before any allocation). Whole-cell connectivity lists colour sites as `Int32`, so with it a colour above 2³¹ − 1 sites is refused, also before any allocation.
  4. 64-bit atomic claims were rejected. I believe M1-class Metal GPUs lack 64-bit atomic max (not checked here), and doubling the claim buffers costs bandwidth on every backend.
- **Tests** (lib/CorePotts/test/runtests.jl, "checkerboard claim priorities (P6.0cd)"):
  - The ≤ 2²⁴ word equals the old formula.
  - Permuted priorities are unique and nonzero over 2¹⁷ indices for five keys, including `j = k`.
  - A site outranks the one Δ further on in 50 ± 1 % of 40 000 draws, for Δ ∈ {1, 2, 3, 64, 4097, 2²⁰}.
  - The key is used (review, MEDIUM): for fixed pairs (j, j + Δ), the winner varies over 40 000 MCS keys at 50 ± 1 %. A keyless mutant, `fmix32(j)`, gives 0 or 1.
  - Keys are distinct across colours and MCS.
  - End to end, `_FORCE_PERMUTED_PRIORITY` puts a 30² GG lattice in the new regime. Over four seeds, Σ accepted ΔH equals the brute-force H(end) − H(start), the volume trackers match a recount, and accepted copies are within 5 % of the index regime.
  - Negative controls, run once and not committed as tests: a colliding-priority mutant fails the ΔH sums, and the keyless mutant fails the key test.
  - Refusal: a 2³⁴-site 1-D lattice. With connectivity, a 3·2³¹-site 1-D lattice.
  - Metal (M1 Pro), verified once and not in the committed suite: the forced regime keeps the tracked ΔH exact on a 60² GG run.
- **Cost, and the regime as a type.**
  - The first version branched at run time on `idbits`.
    - q5 A/B against 99301437: ROCm passed (within ±2 %).
    - CPU checkerboard regressed: GG 72² 1.050 [1.024, 1.060], Akeeb 1.030 [1.023, 1.040]. Controls were within 1 %.
    - The cold-path Philox was inlined into the host loop: `propose_body!` for GG 72² grew from 442 to 616 lines of optimised LLVM IR.
  - The regime is now fixed at cache build by the type of `idbits`: an `Int` (index bits), or `PermutedPriority()`, chosen by `_claim_regime(maxsites)`. `_priority` dispatches on it, so the ≤ 2²⁴ specialisation has no branch.
  - Check (aarch64, Julia 1.12.6): the normalised optimised IR of `propose_body!` for GG 72² is identical to 99301437's, with the same SHA-256 and 442 lines.
  - Tests: `_claim_regime` at 2²⁴ − 1 (24 index bits), at 2²⁴, at 2³² − 1, and forced. Both regimes are reachable through `init`.
  - Device and connectivity coverage (re-review, MEDIUM): lib/CorePotts/test/gpu.jl "permuted claim priorities on the device (D-246)" forces the regime on 60² GG, 3 seeds, and requires tracked ΔH to equal the brute-force ΔH and the volumes to recount. It runs before the ROCm no-double IR scan, so the scan sees `_fmix32` and `_claim_key` (Metal: 10/10). The CPU forced block also runs a windowed `Global` veto, the first compile of the permuted `propose_conn_body!`: tracked ΔH is exact and no cell gains pieces.
  - A scoped re-A/B (checkerboard cases, CPU and ROCm) decides.
- **Note.** `RESERVED_STREAMS` is never read, so nothing enforces stream reservation. This predates this entry and is negligible.

## D-247 Sequential site picks above 2²⁴ sites use two words (2026-10-14; maintainer's request, from the D-237 bias note; coordinator to confirm the number; amends D-237 rule 4)
- **Gap.** `SequentialCPM` and the boundary-site sweep pick a target with `bounded(x, n) = (x·n) >> 32` on one 32-bit word. 2³² inputs over n sites give some sites ⌈2³²/n⌉ inputs and the rest ⌊2³²/n⌋, so the favoured sites are proposed more often. That is a fixed, regular pattern of extra mobility on the lattice. The relative excess is 1/⌊2³²/n⌋: 0.02 % at 10⁶ sites, 2.4 % at 10⁸ and 25 % at 10⁹. Above 2³² sites, some sites were never proposed (D-237 refused them).
- **Rule.**
  1. Up to 2²⁴ sites, where the excess is at most 2⁻⁸, the pick is unchanged and every existing run is bit-identical.
  2. Above 2²⁴, the pick is `bounded64(hi, lo, n) = ⌊(hi·2³² + lo)·n / 2⁶⁴⌋` (UInt128, host only), with bias ≤ n/2⁶⁴.
     - `SequentialCPM` takes the second word from its draw's fourth word, which was unused. That adds no RNG cost.
     - The boundary-site sweep uses all four words of draw j, so it draws local index 1 of the same address, only in the two-word regime.
  3. The regime is chosen once per sweep, from the lattice's mobile-site count (`integ.nmobile`). It is carried in the sweep context's type: above 2²⁴ the caller adds `var"#pick" = TwoWordPick()`. The key is not an identifier, so no relation can take or shadow it. Re-review (MEDIUM) caught the first key, `pick`: a relation of that name broke the sweep with a `MethodError`, and above 2²⁴ the regime would have shadowed it. `mcs`, the field `sweep_ctx` adds, is now also a reserved relation name in `PottsProblem` (`@potts_model` already refused it as a built-in). The sweeps dispatch on it (`site_pick`, `_boundary_pick`), and the one-word methods are `bounded`'s body, so a context without the field compiles to exactly the pre-D-247 loop. The boundary sweep follows the lattice's count, not its list's current length, so a short list on a lattice above 2²⁴ also takes two words. That is equally exact.
     - **Why a type.** The first version branched in the loop (`nsite > 2²⁴`). It was loop-invariant, but the cold two-word path was inlined. The coordinator's CPU A/B of that version showed the one-word sweeps regressing. The coordinator asked for a function barrier instead, as D-246 did for checkerboard claims.
     - **Verified against 99301437.** The optimized typed IR of `sequential_mcs!` and `boundary_site_mcs!` is byte-identical on GG 72² and cubes 16³ for both sweeps. Their `code_llvm` is identical once function-symbol numbers are normalised (Julia 1.12.6, aarch64). A ternary on the context's fields still left dead `nothing` statements, `get` left an empty block, and a wrapper that called `bounded` added one more. Each of these moved the IR hash, so the code avoids all three.
  4. D-237 rule 4, the refusal of more than 2³² mobile sites, is narrowed. With two words every site is reachable on a plain all-mobile lattice, which indexes sites as `Int`. The boundary list (`BoundaryCache.list`/`pos`) and a frozen mask's mobile-site list (`MaskMobility.sites`) store sites as `Int32`. So `init` refuses `SequentialCPM(; skip_interior = true)`, or any algorithm with a frozen mask, on more than 2³¹ − 1 sites (`_check_site_lists`, an `ArgumentError`). Before, these failed mid-run with an `InexactError` between 2³¹ and 2³², or died after allocating. Widening those lists to `Int64` is a separate item; D-253 did it and removed this refusal.
- **Why a threshold.** Up to 2³² sites the two-word pick refines the one-word one: it gives the same site, or the next one when the low word carries, with probability about n/2³³. Switching everywhere would leave short runs almost unchanged but move pinned long runs; p6_4b1's OpenVT run would see a few carries. A threshold keeps every pin. Lemire's rejection step was not chosen, because its rare redraws would also move pins at any size.
- **Tests** (lib/CorePotts/test/runtests.jl, "rng: two-word site picks (D-247)"):
  - `bounded64` equals the BigInt ⌊x·n/2⁶⁴⌋ and stays in 0:n−1.
  - It refines `bounded` up to 2³² (difference 0 or 1).
  - At n = 10⁹ the one-word map draws the 2³² − 4n five-input sites 34.3 % of the time. This is the negative control, and it shows the bias is real. The two-word map draws them at their 29.5 % share (400 000 draws each, ±0.003).
  - The threshold sits at 2²⁴.
  - `_FORCE_TWO_WORD_PICK` on 30² GG, for SequentialCPM and for skip_interior over 4 seeds: Σ accepted ΔH equals the brute-force ΔH, volumes match a recount, and acceptance is within 5 % of the unforced run. Unforced runs are unchanged. At 30² a carry has probability about 10⁻⁷, so this checks exactness, not the wiring.
  - The hook reaches the helper both sweeps call.
  - **Replay oracle (review, MEDIUM 1).** On 4100² (above 2²⁴ sites, unforced), every site borders the other of two interleaved cells. A constraint refuses every copy and records each attempt's target, so σ never changes. The first 300 000 targets of `SequentialCPM` and of `skip_interior` must equal a test-side replay from `draw`: words 1 and 4 for the sequential sweep; for the boundary sweep, word 2 and local index 1's word 1 over B's list. More than 100 of them must differ from the one-word replay (about 0.2 % carry).
  - `_check_site_lists` refuses a bare 2¹⁶ × 2¹⁶ lattice with `skip_interior` or a frozen mask, and accepts it otherwise. (Removed with the refusal by D-253.)
  - Mutants: `bounded64 ≡ 0` fails both sweeps. "lo ignored" (`hi·2³²` only) fails the replays. "Hook ignored" fails the hook checks.
- **Frozen one-word replay.** p6_9a_global_connectivity.jl:271-272 replays sequential targets with the one-word pick. It is valid below 2²⁴ sites, which covers all its lattices. A run above 2²⁴ would need the two-word replay.
- **Pins.** Nothing frozen changes. The one-word path's numbers are unchanged, and since rule 3 its IR is too. p6_0bk2's `P60BK2_IR` hashes are again D-237's values (GG 72² `96510374…529e38`, cubes 16³ `76c7b816…177545d2`), recomputed on this branch.
  - An earlier commit on this branch (d6fce691) re-pinned them for the in-loop branch. That re-pin had the maintainer's approval and the D-250 AUTO classification. Both p6_0bk2_skip_interior.jl and its frozen.toml entry are now restored byte for byte to fd7abb33, so no re-freeze remains to classify.
  - The pin now guards the barrier: a change that leaks the two-word path into the one-word sweep moves the hash.

## D-248 PC branch checks run in two lanes: suites on the CI cores, A/Bs exclusive (2026-10-14; maintainer-approved: two-lane policy, the pueue install and CI yielding; number reserved by the coordinator; amends D-232's core use; under D-157, D-242)

- **Why.** On 2026-10-14 the load was 1.0 on 32 threads, while q5 and q6 waited hours.
  - Each queue item ran its suites and then its A/B. The suites ran serially on the 4-core benchmark slice (74–94 min per item), and the next item's suites waited for the previous item's A/B.
  - CI used 0-11/16-27 for about 2.6 h of the previous 25 h.
  - Items were chained by `while kill -0 $(cat prev.pid)` loops in one shared checkout, which left stale "waiting for" status text.
- **Lane S (suites).** `tools/pc/item.sh` runs one item at a time in pueue group `suites`.
  - Each item has its own worktree, `~/potts-ci/<item>`. The steps are instantiate and precompile (as CI does), the frozen check, the unchanged `.github/ci/parallel.sh` on 0-11/16-27, and then the optional docs build and extra commands.
  - Every Julia process runs in a systemd user scope with `MemoryMax=24G` and `CPUWeight=10` (`tools/pc/julia-scoped.sh`). `OPENVT_PACKAGE_BULK` is exported as before.
  - **CI yields nothing to it.** Before each step the script waits while a `Runner.Worker` process exists. A step that a CI job interrupts is killed by its process group and re-run after the job ends, inside the same pueue task. The runner itself is never paused.
- **Lane A (A/B).** `tools/pc/ab.sh` runs in pueue group `ab`.
  - It first **drains** lane S: it pauses the group with `--wait` and waits until no suites task runs. It never freezes one, because a frozen process keeps its KFD handle (which `wait_idle(gpu = true)` counts as busy) and its memory traffic moves the controls (D-242).
  - It then runs `benchmark/ab.jl` unchanged, and releases lane S when no other A/B is queued and `~/potts-ci/lane-s.hold` is absent.
  - D-242 still governs: quiet windows announced by the coordinator, batching at the coordinator's discretion, and scoped A/Bs. Nothing on 12-15/28-31 or on the GPU overlaps an A/B.
- **Queue.** pueue 4.0.4 (static release binary in `~/.local/bin`, sha256-checked) runs as the user service `pueued`. An A/B is queued with `--after` its suites task, so it runs only when they pass.
  - PID files stay: `<item>-run.pid`, `<item>-step.pid` (the running step's process group) and `<item>-ab-<backend>.pid`. Jobs are killed by PID file or `pueue kill`, never by pattern.
  - Status and log files keep their names in `~/potts-ci`.
- **Checks (PC, 2026-10-14, stub commands).**
  - **CI preemption.** A step interrupted by a stand-in CI process was killed with its children, waited and re-ran, and the task succeeded.
  - **Drain.** With one suites task running and one queued when an A/B was added, the running one finished, the queued one waited until the A/B ended, and then it ran.
  - **Still to measure.** A full lane S run's wall time and its total `memory.peak`, on the first real item.
- **Not adopted.** Scoping branch suites to the change: a full `parallel.sh` run costs about 25 min, and AUTONOMY §7.4 requires every suite on the merged tree. Running suites on the Mac: D-157 stands.
- **Separate, not approved yet.** Shrinking the BIOS VRAM carve-out (64 GiB) in favour of GTT, so the OS sees about 120 GB. This needs the maintainer at the PC.
- **Switch-over.** Between items, after q3, q5, q6 and q7. Those items' scripts and checkouts are not changed.

## D-249 American spelling in docs and comments; `openvt_colony_panel!` keywords `color`/`state_colors`; 15_openvt_f1_f4.jl re-frozen (2026-10-14; maintainer: "yes the style pass is mine, commit it"; re-freeze approved by the user, 2026-10-14; amends D-175's pin)
- **Style.** Prose in the docs, docstrings and comments uses American spelling (`docs/design/STYLE.md`; CLAUDE.md points docs prose there). No identifier was renamed except the two keywords below.
- **Keywords.** `PottsModels.openvt_colony_panel!` takes `color` and `state_colors`. `colour` and `state_colours` are gone: a plain rename, every caller updated, no alias (amendment of 2026-10-15 below).
- **Re-freeze.** `reproductions/15_openvt_f1_f4.jl` gains one testset: the American keywords work and an unknown `color` is an ArgumentError. Nothing else in the file changed. sha256 `687dd91d…d4ff` (was `911cc88b…7129` while the testset also checked the deprecated aliases).
- **Amendment, 2026-10-15: the frozen pages (user: "Both (a) and (b)", 2026-10-15, coordinator's AskUserQuestion).** American spelling in the comment prose and rendered strings of the frozen Literate pages `reproductions/09_cell_sorting.jl`, `01_merks.jl` and `10_akeeb.jl`, and of `15_openvt_monolayer.jl` (not frozen); in those four pages no code changed outside comments and strings. Page 15 also checks itself at build time: it includes `reproductions/data/15/checkerboard-2026-10-10/page_quotes.jl` and calls `cb_check`, which requires the page to quote phrases that file generates. `page_quotes.jl` (not frozen, in no provenance toml) now emits American spelling in its own phrases and maps the record's `author_question` text ("characteris", the only British stem in that column) for display only; the record (`entry/deviations.tsv` and the rest of `entry/`) and its data keys (`colours`, `colours_chain`, `T_c64`) are unchanged. `cb_check` passes on the converted page and fails, as it should, with the unconverted `page_quotes.jl`. Two assertions of `test/reproductions/15_openvt_checkerboard_page.jl` match the American "colors" (the chain/monolayer color-count paragraph and the ablation contrast arm), in their original form; nothing else in it changed. `15_openvt_checkerboard.jl` is unchanged: its cause vocabulary classifies `entry/deviations.tsv` (data, which has no "colour-lagged" row), not page prose. Re-pinned to D-249 in `lib/PottsModels/test/frozen.toml`: `../reproductions/09_cell_sorting.jl` (was D-239), `../reproductions/10_akeeb.jl` (was D-241), `../reproductions/01_merks.jl` (was D-240) and `reproductions/15_openvt_checkerboard_page.jl` (was D-226); new sha256 b6bf9f5b…9e0c (09), 273c586b…7377 (10), 5e1da9a7…5940 (01) and ae87f6da…6ee0 (checkerboard page). Records keep their historical `page_sha256` values; no test or build step compares them with the current pages. The OpenVT submission-package text (`benchmarks/openvt_package.jl`) stays British.
- **Amendment, 2026-10-15: no deprecation aliases (user: "we should leave no depreciation warning, or any bloat from any refactor at the moment, until the paper is released", 2026-10-15).** The `colour`/`state_colours` keywords and their `Base.depwarn` blocks are removed from `openvt_colony_panel!` (PottsModelsMakieExt), with the docstring line; the two `@test_deprecated` lines leave `15_openvt_f1_f4.jl`, re-pinned above. No caller used the British names (the three reproduction scripts were updated in 2b85a8b3). Until the paper is released, a rename is a plain rename: no aliases, forwarding methods or deprecation warnings (as `lib/MakiePotts/AGENTS.md` and `lib/MakiePotts/CONTRIBUTING.md` already say).

## D-250 Re-pins of declared recorded values proceed without a per-edit maintainer OK; `tools/frozen_diff.jl` classifies (2026-10-14; maintainer-approved: "Approve, with P60BK2_IR pinned", then narrowed by the maintainer to "Re-pins only" after two adversarial review rounds; in effect once the review APPROVEs and the change is pushed; amends AUTONOMY §7.3.1)

- **Why.** Between 2026-10-13 20:16 and 2026-10-14 19:24 UTC the maintainer answered 8 re-freeze asks. The waits were measured from the session transcripts, from the end of the asking turn to the reply.
  - The median wait was 10 min. Three took 79, 86 and 116 min, at night or bundled with a push question.
  - Code-hash re-pins (`P60BK2_IR`) recur with every change to the sequential sweep's code, under D-237 and again for q6.
- **Review.** Round 3 (re-pins only) found no false AUTO for `P60BK2_IR`. Its MEDIUM and LOW findings are fixed here: pins on new entries, call-argument strings, span ends, tree comparison of other statements, all errors exit 2, and ci.yml and parallel.sh guarded.
- **Scope: re-pins only.** Wording and additions were dropped after two review rounds of a general classifier for Julia test code.
  - Round 1, a denylist: more than 20 false AUTOs, some confirmed at runtime to make frozen tests pass vacuously or never run.
  - Round 2, an allowlist: still 4 HIGH false AUTOs. These were data aliases treated as fresh, global methods defined in a testset body, unchecked signatures, and destructuring into globals. On frozen Literate paper pages, comments and `Markdown.parse` tables are themselves the pre-registered record.

  A safe general analyser did not look achievable. This version covers only the case that recurs and can be checked by construction. Of the 8 measured asks, it would have covered only the code-hash re-pin, which waited 1 min. Its value is the recurring case, not the long waits, which came from timing.
- **The rule.** A re-freeze may proceed without the maintainer's OK only when all of these hold:
  - the **base's own copy** of the tool (`git show <base>:tools/frozen_diff.jl`) prints AUTO for every changed frozen file;
  - a fresh reviewer APPROVEs the change (§7.3.3);
  - the DECISIONS entry named by frozen.toml's `decision` field quotes the output;
  - the suites pass.

  Otherwise the coordinator asks the maintainer, as before.
- **What AUTO means.** Every difference is a plain String literal inside a `const NAME = …` whose NAME the file's `pins` list declares **at the base**.
  - The string must be a `=>` value or a vector element. A string passed to a call (`parse(Float64, "0.05")`, `Regex(…)`) is code.
  - Within that constant, `=>` keys, numbers, calls, interpolations, string macros and all other structure must stay. Types are compared as well, so `7` → `7.0` counts as a change.
  - Comments may change only on the constant's own lines, which end at its last code line.
  - Every other statement parses to the same tree, every other line is byte-identical (comments included), and the line count is unchanged.
- **Always the maintainer.**
  - Any other change.
  - Any change to a `pins` list, and a new frozen.toml entry that declares pins. A first freeze needs no maintainer, so it may not declare pins unseen.
  - Any change to `tools/frozen_diff.jl`, `frozen.jl`, the test runners (`lib/PottsModels/test/runtests.jl`, `test/runtests.jl`), `.github/workflows/ci.yml` or `.github/ci/parallel.sh`. A push cannot loosen the tool, or how frozen files are run, in the same step that uses it.
  - A removed or renamed frozen file, or a data file.
  - Errors of any kind, which never give AUTO (exit 2): a parse error, a TOML error, a ref that is not a commit, a base without the tool, or running a copy other than the base's.
  - The base-copy check holds for honest use. A loosened copy could simply delete it, which is why the reviewer and the coordinator apply the rule rather than CI.
- **Pins.** `acceptance/p6_0bk2_skip_interior.jl`: `P60BK2_IR`, the sha256 of the optimized typed IR of `sequential_mcs!`. It is a code-shape artefact with no scientific content.
  - The plain-String check is positional: a pinned string read elsewhere as `parse(…)`, `Regex(…)`, a path or a `Symbol` would still pass. So pin only consts whose strings are recorded values that are compared and never parsed, used as a pattern or path, or turned into a Symbol. Checking that is part of the maintainer's pin decision. `P60BK2_IR` qualifies: it is only compared with a computed sha256.
  - Simulation-output fingerprints (`P60*_FINGERPRINTS`, `P64B1_SEQ_OPENVT`, `P60O_PINS`) stay with the maintainer, because a changed fingerprint means a changed trajectory.
- **Oversight.** The coordinator lists every AUTO re-pin in its next report to the maintainer, with the output and the DECISIONS entry. The maintainer may veto within 24 h; a veto is undone by a new commit (no force-push, D-025).
- **CI.** CI checks out the full history (`fetch-depth: 0`) and runs `tools/test/frozen_diff.jl`. It has four groups:
  - 6 passing cases;
  - 29 negative controls, each required to change the source;
  - 14 end-to-end checks in a scratch git repository: the base copy, the guarded tool and ci.yml, a `pins` change, a new entry declaring pins, a dropped entry, a parse error, a TOML error, a bad ref, no tool at the base, and the candidate's copy refusing to run;
  - 8 recorded re-freezes, each compared with a declared pin so that none passes vacuously. D-237's p6_0bk2 re-pin is AUTO with `P60BK2_IR` declared. D-237's fingerprints, D-238, D-239, D-241, D-249 and the P6.5a2 fix need the maintainer.

  CI then runs the base's copy on the pushed range and logs the verdict. MAINTAINER is an audit line, not a failure; a crash fails the step. CI does not enforce the rule; the coordinator and the reviewer apply it before the push.
- **First use.** The tool must be at the base, so the first AUTO is possible only for a re-freeze based on a commit that already contains this change.

## D-252 CPU A/B children skip BenchmarkTools' GC scrub (`gctrial`); device runs keep it; every CPU sample is checked for GC (2026-10-15; maintainer OK to take it to review, from a measured A/B pair; adversarial review round 1 applied; under D-171, D-179, D-242)

- **Why.** On the PC, one A/B child process took 71 s on the CPU (16 cases) and 97 s on ROCm (8 cases). The timed steps were only 1.7 s and 0.1 s of that (stage profile, 2026-10-15, checkout at 99301437, logical CPU 12).
  - Each `run(@benchmarkable …)` begins with BenchmarkTools' `gctrial` scrub, three `GC.gc()` calls at about 0.65 s each, once per trial before its first sample. That is about 2 s per measurement.
  - With `gctrial = false` the same measurement takes 0.02–0.04 s, as does a plain loop. On the CPU the benchmark runs took 38.2 s of the child's 71 s, about 36 s of it scrubbing (16 × ~2.2 s); over 32 children that is about 19 min per CPU A/B.
- **Evidence (CPU only).** The same CPU A/B, 99301437 → 94f6b516, all cases, 8 rounds, no disturbed runs, was run twice with one harness: with the scrub, then without it.

  | | gctrial on | gctrial off |
  |---|---|---|
  | wall time | 42 min | 23 min |
  | largest control deviation (GG sequential) | 0.0452 | 0.0490 |
  | largest control deviation, other cases | about 1.0 % | about 0.8 % |
  | largest control interval half-width | 0.0245 | 0.0147 |
  | verdict | pass (margin 1.0048) | UNREADABLE (margin 1.0010) |

  - The candidate ratios agree between the runs, e.g. Akeeb 0.98 / 0.97 and Merks 2008 0.996 / 0.997.
  - The verdicts differ only because GG's control deviation, about 4.5–4.9 % in both modes with the control copies faster, sets the margin. The scrub neither causes nor contains it; that offset is a separate, open investigation.
- **Why the scrub hardly matters on the CPU.** It sets the heap state before sample 1 only; `gcsample` is false.
  - With `setup` building a fresh integrator and `evals = 1`, allocation happens before every sample, so the scrub never governed samples 2–60. The median over ~60 samples barely depends on it.
  - A child runs single-threaded, and a CPU step that allocates nothing cannot start a collection inside a sample.
  - The gate's warm-allocation check (`gate.jl`, the minimum of `@allocated` over five calls on MCS 4–8) supports this but is weaker than a per-sample check: it times different MCS, and a minimum hides occasional allocations.
- **Checked on every run instead of argued.** Each `ABR` line now ends with three fields:
  - the trial's largest per-sample GC time (ns);
  - the minimum allocations over the trial's samples;
  - the minimum bytes over the trial's samples (BenchmarkTools keeps the minimum, so these two show only allocation present in every sample; the GC field is the check).

  `ab.jl` reads only fields 2–4. On the CPU, a GC time above zero in any sample is reported as `DISTURBED` ("a GC ran inside a timed sample of …"), so the A/B exits 3.
  - That reason is not machine noise. A child runs one thread with no interactive threads, finalizers never start a collection, the step does not yield, and the GC count is read after `setup`. So a collection in a sample means the timed step allocated, which recurs on re-timing.
  - This amends the exit-3 action of D-171 and AUTONOMY.md (its exit-3 line, "re-time with the machine idle") for this cause only. Do not re-time: run `gate.jl` on the side the log names (`round r <side>:`). On the candidate it is an allocation regression; on the base it is a pre-existing one to report. Exit 3 still takes precedence over 1, so an allocating, slower candidate shows here, not as REGRESSION. `benchmark/README.md` states the same.
- **Devices keep the scrub.** The ROCm harness wait (`gate.jl` `device_sync(::ROCBackend)`) spins on `AMDGPU.HIP.isdone`, which allocates 16 B per call (D-179). That is why the library waits through a raw `ccall`.
  - So every ROCm sample allocates, and a GC (with device-array finalizers from the previous case's setup integrators) can start inside a sample.
  - The gate never checks device allocations (`measure` records 0 off the CPU), and nothing here was measured on ROCm or Metal.
- **The change.**
  - In `ab.jl`, `gctrial` defaults to off for `cpu` and on for `rocm` and `metal`. `--gctrial` or `--no-gctrial` overrides it, the child always receives the explicit flag, and the log header says "gctrial on" or "gctrial off".
  - In `ab_one.jl` without a flag, the default is off for the CPU variants and on for device variants. (D-254 removed the D-090 legacy form, which also kept the scrub.)
  - `gate.jl` keeps its scrub: it checks allocations, its timings are informational, and it runs rarely.
- **Repeat plan.**
  - **CPU:** no repeat pair. The next routine CPU A/B must show zero GC time in every sample (no `DISTURBED` from the new check). If it does not, a reversed-order repeat (off first, then on) on 99301437 → 94f6b516 decides.
  - **ROCm and Metal:** unchanged (scrub on), so no pair is needed. Turning it off there would need its own on/off pair.
- **Effect.** About 19 min less per CPU A/B (measured 42 → 23 min). ROCm A/Bs are unchanged.

## D-253 Site lists and mask counters take Int64 above 2³¹ − 1 sites (2026-10-15; maintainer's request, "fix the Int32 site lists now"; number reserved by the coordinator; supersedes D-247 rule 4's refusal; P6.0cd)

Amended by D-342 (2026-11-27): Int64 values work on Metal; only 64-bit atomic adds are missing, which `_atomic64` names. Every lifecycle stage uses the paired 32-bit form there.

- **Gap.** Three structures stored site indices or site counts as `Int32`:
  - the boundary-site sweep's list and positions (`BoundaryCache.list`/`pos`);
  - a frozen mask's mobile-site list (`MaskMobility.sites`), from which `SequentialCPM` draws its targets;
  - the counters of a mask refresh: the change in the mobile count and the number of changed sites. These are `MobileCounters` for the standard rule and `mcnt` in the device lifecycle. They run on every backend, so this part also affects the GPU.

  D-247 refused the first two above 2³¹ − 1 sites. The counters were not guarded. A refresh that changed 2³¹ or more sites at once would have wrapped the mobile count. A changed-site count that wrapped negative also skipped the rebuild of the mobile-site list.
- **Rule.** The element type is `site_index_type(nsite)`: `Int32` up to 2³¹ − 1 sites, `Int64` above. It is chosen once, when the list or counter is built, from the lattice's site count. It is part of the array's type (`BoundaryCache{N, K, FZ, I}`, `MaskMobility{M, Vector{I}}`, `MobileCounters{D, I}`), so no loop branches on it. The counters' increments are `one(eltype(counter))`, and their resets are `zero(...)`.
  - A lattice that fits keeps its `Int32` arrays. The typed IR and LLVM of `sequential_mcs!` and `boundary_site_mcs!` (GG 72², cubes 16³) equal 99301437's once the new type parameter in the printed `BoundaryCache{…, Int32}` is normalized. `P60BK2_IR` is unchanged.
  - `init` no longer refuses `skip_interior` or a frozen mask on a large lattice (`_check_site_lists` is removed).
  - Above 2³¹ − 1 sites the lists take twice the memory: 16 bytes per site for the boundary cache's list and positions, and 8 per mobile site for the mask. The device counters need 64-bit atomic adds. ROCm and CUDA have them. Metal does not: an Int64 `Atomix.@atomic` add fails to compile there (`InvalidIRError`, checked on Apple silicon). A backend trait `_atomic64(backend)` is `true` by default and `false` in the new `CorePottsMetalExt`.
    - Without 64-bit atomics, `init` refuses a lattice above 2³¹ − 1 sites whose mask follows the state, and says to run it on the CPU, ROCm or CUDA (an `ArgumentError` from `_mobility_scratch`).
    - The device lifecycle's counter stays `Int32` there. It is unused unless the mask follows the state, and that case is refused, so such runs need no refusal.
- **Tests** (lib/CorePotts/test/site_lists.jl). `_FORCE_WIDE_SITES` selects `Int64` on a 30² lattice. Each case runs twice, with 2 seeds, and the two runs must be bit-identical: σ and kinds at every MCS, attempts, accepted copies and refreshes. The cases:
  - a mask changed by a transition, under `SequentialCPM`, `skip_interior`, and `CheckerboardCPM` with the host and the device lifecycle planner;
  - a mask changed by a removal (the attempt count follows the mobile count);
  - a static mask, and no mask, under `skip_interior`.

  Each case also checks that every list and counter it builds has the forced type, and `Int32` unforced. On the device (lib/CorePotts/test/gpu.jl), a backend with 64-bit atomics must give the Int32 run's σ and attempts. On Metal, the forced width must be refused for a mask that follows the state, and a static mask must still run. Metal locally: 393/393. The threshold `site_index_type(2³¹ − 1) === Int32` and `(2³¹) === Int64` is tested. CorePotts: 16163/16163.
- **Not covered.** These `Int32` limits remain, each with its own guard:
  - the device lifecycle's moment scratch (`_scratch_ok`: such a cell divides only on the CPU);
  - whole-cell connectivity's color lists (refused above 2³¹ − 1 sites per color, D-246);
  - `Int32` cell ids and volumes (σ, `cell.volume`).

  The review found two more, with **no guard** above 2³¹ − 1 sites. Both broke P6.0cd's "refuse, never wrap". The amendment below fixes both:
  - **Conversions** (convert.jl:315, :403). `sc.first[r]`, the lowest converted site of a region, is an `Int32` atomic min of `i % Int32`, and the `created` test compares it with `i % Int32`. Above 2³¹ − 1 sites the indices wrap. The wrong site is taken as the lowest, and the creating write goes to a wrong site. Above 2³² two sites can both see `created`.
  - **Connectivity floods** (pieces.jl:121, 167, 187, 305, 325). `FloodScratch.stack` is `Int32`, filled with `Int32(r)`. Above 2³¹ − 1 sites this throws `InexactError` mid-run on the CPU, and is a kernel throw on a device. D-246's guard (checkerboard.jl:241) counts sites per color class, so a 2D lattice of about 9·2³¹ sites passes it.
  - LOW: the `Int32` `_FLAG_CONVERTED` counter (convert.jl:316) feeds only `== 0` checks, so it misfires only at exactly k·2³² conversions.
- **Amendment (2026-10-15; branch fix/site-index-paths; coordinator-approved under P6.0cd's "refuse, never wrap").** Both open paths now use the same pattern: `site_index_type`, carried in the array's type.
  - **Conversions.** `convert_scratch` builds `#cv_first` and the flags (`CONVERT_FLAGS`, so `_FLAG_CONVERTED` too) with the lattice's width. The pass takes its literals from them: `i % eltype(sc.first)`, `typemax(eltype(sc.first))`, and `one`/`zero(eltype(sc.flag))`. `created` therefore compares unwrapped indices. A backend without 64-bit atomics (Metal) refuses an `@convert` model above 2³¹ − 1 sites at `init` (`_check_convert_atomics`, an `ArgumentError`).
  - **Floods.** `FloodScratch.stack` is `site_index_type(nsites)`, and `_flood!` writes `eltype(stack)(r)`. The window's `MVector` stack takes that type through a new last argument of `_keeps_window`, `eltype(ctx.flood.stack)`. No atomics are involved, so Metal needs no refusal.
  - **Function barrier (review, blocking).** `site_index_type` reads a `Ref`, so a `FloodScratch` built inside a function infers as `FloodScratch{…, S, …} where S`. `recompute_pieces` built one and flooded in the same loop, so every `_flood!` call dispatched dynamically. The reviewer measured 1000² at 12.0 → 19.2 ms (100 cells) and 13.5 → 65.1 ms (5000 fragmented labels). It runs at problem build and, through `_rebuild_pieces!`, in every host lifecycle event round of a model with `pieces` columns.
    - Fix: `recompute_pieces` builds the scratch and passes it to `_recompute_pieces!`, which holds the loop.
    - Measured on this Mac, base → branch: 100 blocks 14.36 → 14.15 ms (face) and 21.40 → 21.27 ms (full); 5000 labels 13.34 → 13.08 ms and 21.75 → 21.44 ms.
    - `_rebuild_pieces!`'s typed IR is identical to base. `recompute_pieces` infers `Tuple{Vector{Int32}, Vector{Int32}}`.
    - The other run-time-typed constructions (`BoundaryCache`, `mobility`, `convert_scratch`, `connectivity_ctx`) make at most one dynamic call after construction, not one per site.
    - LOW, left as is: `_host_ctx` (src/problem.jl) holds the same non-concrete type. It has three callers, all host analysis entry points that build a fresh context on every call and allocate anyway, so each makes one dynamic call per evaluation and none loops over sites:
      - `energy_change` (src/problem.jl);
      - `total_energy` (src/problem.jl);
      - `_killing_credit` (src/codegen.jl), which also takes a lock and fetches its generated function on every call.
  - **IR at ≤ 2³¹ − 1 sites.**
    - Both trees ran these, and compiled the same 30 concrete specializations:
      - CVDevice (`@convert`) and CGWindow (`Global(; window = 1)`);
      - under `SequentialCPM` and `CheckerboardCPM`;
      - the specializations: the `_cv_*` bodies, `_flood!`, `_keeps_exact`, `_keeps_window`, `global_keeps`, `propose_body!`, `commit_body!`, `_conn_color!` and `sequential_mcs!`.
    - Their optimized typed IR is byte-identical to 26c1ebdc's. The exception is `_keeps_window`'s added `Type{Int32}` argument, a singleton, in its signature and at its one call site. The bodies are identical.
    - LLVM: the `code_llvm` of the same 30 also matches, once runtime type-tag addresses and line order are normalized. The only differences are that signature, and GC-root slot numbering in the host-side `_conn_color!`.
    - Warm `step!` allocates 0 bytes on both trees, for both models under both sweeps.
    - Not identical: the non-concrete specializations, compiled through dynamic dispatch with `Any` arguments. Base has six of `_flood!`, at a concrete `FloodScratch{…, Vector{Int32}, …}`. The branch has three, at `FloodScratch{…, S, …} where S`. These come from inferring a construction. The one per-site loop that inherited the non-concrete type, `recompute_pieces`, now has the function barrier above.
    - Scope: the evidence is the two fixtures, not Akeeb or OpenVT. Only generic code changed, and at ≤ 2³¹ − 1 sites every array type is unchanged (`Int32`). The frozen PottsModels files that run these paths (p6_5b, p6_9a, the OpenVT entries) are left to the PC suites.
  - **Tests.**
    - Forced width (`_FORCE_WIDE_SITES`, read at construction):
      - test/convert.jl: CVDevice's 4 conversions give exactly one `created` (`births == 1`) and the Int32 run's σ at every MCS, under both sweeps. `#cv_first` and the flags are `Int64` when forced and `Int32` otherwise. On the device, the run equals the CPU's, or on Metal it is refused.
      - test/connectivity_global.jl: CGWindow under the exact flood (`SequentialCPM`) and the window (`CheckerboardCPM`, whose deferred refusals are > 0) gives the Int32 run's σ, accepted copies and deferred refusals. The stack is `Int64` when forced.
    - Index math at real indices (lib/CorePotts/test/site_index_math.jl; the P6.0cd Accept line). The kernel bodies run on 2³²- and 2³³-site lattices whose site arrays are sparse `AbstractVector`s.
      - `_cv_decide_body!` and `_cv_writes_body!`: at sites 2³¹ + 10, 2³² + 10 and 10, the lowest site is exact, and `created` holds at that one site only. A reintroduced `% Int32` fails all three cases: it gives a negative lowest site, and a second `created` at the wrapped 2³² + 10.
      - `_flood!` at sites ≈ 2.6·10⁹ reaches the cell, while an Int32 stack throws `InexactError` (the negative control).
      - `global_keeps` refuses the splitting copy, both exactly and in the window.
    - **Coverage gap:** the forced-width flood and window never run on a device. CGWindow is a Float64 fixture and fails on Metal at both widths ("unsupported use of double value"); that predates this change. The device @convert test covers the Int64 conversion scratch.
    - Results: CorePotts 16163/16163 and the index-math testset 8/8; Potts convert.jl (the D-253 testset 7/7) and connectivity_global.jl (9/9); Metal device @convert 4/4.

## D-254 Back-compatibility shims removed before the paper (2026-10-15; user ruling of 2026-10-15; frozen re-pins approved by the user, 2026-10-15; amends D-066 item 3, D-075, D-090, D-092, D-189, D-193, D-245, D-252)

- **Ruling.** Until the paper, the library has no deprecation aliases, legacy forms, old-data conversions or test-only fixture models. A breaking change is fine when every caller, test and doc changes in the same commit. This extends the D-249 amendment ("no deprecation warning, or any bloat from any refactor") from keyword aliases to every compatibility path.
- **Removed.**
  1. `CorePotts.Lifecycle`: the 10- and 11-argument positional forms (before P6.5a references and the P6.5b ownership hook). The keyword constructor and the full 12-argument form remain.
  2. `CorePotts.CPMFunction`: the 13- and 14-argument positional forms (before D-140 `track` and P6.9a `connectivity`). The keyword constructor and the full 15-argument form remain.
  3. `CorePotts.HostPhase(f!, every::Integer)`. Use `HostPhase(f!; every)`.
  4. The D-090 A/B form `ab.jl <base> <candidate> <case> <sequential|checkerboard> [rounds]` (`islegacy`, `legacy_main`), the two-argument `ab_one.jl <case> <alg>` form with its bare `AB <median>` line (`AB_LEGACY`), and the `parse_ab` rule that read `sequential` or `checkerboard` in the backend position as `cpu` with that `--alg`. `ab.jl` takes only the paired form, with the backend `cpu`, `rocm` or `metal`; any other backend is an error. `--child=<file>` (already used by the tests) is now documented in the `ab.jl` header.
  5. `ab_one.jl`'s `BoundarySiteCPM()` fallback for checkouts from before D-198: the `boundary` variant is `SequentialCPM(; skip_interior = true)`. The `ABSKIP` mechanism stays.
  6. `tools/exclusive.sh`'s compatibility with the pre-D-090 lock script: the comments and README text, and the transition test `benchmark/test/exclusive_transition.jl` (deleted with its queue-robustness testsets, by user ruling). The 3 h stale rule stays: the frozen `p6_0s_v7_tooling.jl` checks it.
  7. `_birth_layout`'s old-state conversions (`src/problem.jl`): dropping a given state's serials (with a warning, `_serials_assigned`) for a model that never reads `birth`, and synthesizing `birth = slot` with a fresh counter for a pre-serial state of a model that reads it. A state given to `remake`, `reinit!` or a checkpoint resume must now have the model's serial layout (`_check_births`): the `birth` column and the `NEXT_BIRTH` counter exactly when the model reads `birth`. Anything else is an `ArgumentError` naming the model. This includes a state with a `birth` column given to a model that never reads `birth`, which before had its serials dropped with a warning. This amends D-245's "Old checkpoints" bullet and D-066 item 3's conversion. `_convert_layout`, `_ode_layout` and `_track_layout` stay.
  8. The connectivity rule symbols `rule = :local` and `rule = :arc_or_pair` (`_CONNECTIVITY_RULES`, D-189/D-193 aliases). Only `Local()`, `ArcOrPair()`, `Simple()` and `Global()` are accepted; a Symbol is the ordinary `ArgumentError` for a wrong `rule`. `docs/src/manual/connectivity.md` loses its "Old names" section, including the `components(old; scope = Global())` migration row. The new "Ring builtins" section presents `ring_cells`, `ring_medium`, `ring_arcs` and `local_components` as current builtins (user ruling: they stay), with their fold equivalents as an explanation.
  9. The `@sweep` solver-keyword migration error ("`@sweep` no longer takes …", D-075) and its `faq.md` row. A solver keyword in `@sweep` gets the generic unknown-keyword `ArgumentError`, which names the keyword (the frozen `p6_0c_solver_placement.jl` checks only that).
  10. `SingleDivisionFixture` leaves PottsModels: export, source (`src/openvt.jl`) and precompile-workload entry. Its unchanged `@potts_model` source is in `lib/PottsModels/test/fixtures.jl`. That file is included, guarded by `isdefined(Main, :SingleDivisionFixture)`, by `lib/PottsModels/test/runtests.jl`, `test/gpu.jl`, `test/ports/symbolic_models.jl`, `test/birth_skip.jl` and `tools/fingerprint_compare.jl` (from the checkout's own test environment). The 19 frozen files that use the bare name are unedited, and its fingerprint is unchanged (`0x13a4ddc2bb677287`). `siblings.jl` drops its entry, because it enumerates `names(PottsModels)`.
- **Frozen re-pins (user-approved, 2026-10-15).** Each edit is the minimum the removal needs; no assertion is weakened beyond its alias or legacy arm.
  - `acceptance/p6_0af_lifecycle_followups.jl`: the unfused twin calls the full positional forms, `Lifecycle(…, nothing, nothing, nothing)` (before, release, owner_changed: the values the 10-argument form filled in) and `CPMFunction(…, f.sys, f.track, f.connectivity)`. The test's models have neither `track` nor `connectivity`, so the twin is unchanged. sha256 `ec48cf52…70df` (was `0eebef43…a0ce`, D-157).
  - `../../../benchmark/test/p6_0s_v7_tooling.jl`: L2 now describes the paired form. The lock scenario runs `ab.jl <base> <cand> fake_case cpu 4 --alg=sequential --no-control --no-warm --child=benchmark/ab_one.jl`; the relative child resolves to each stub checkout's own `benchmark/ab_one.jl`, which prints an `ABR` line. The order assertion becomes the paired form's rotation, `repeat(["base", "cand", "cand", "base"], 2)`. Its intent holds: 8 fresh children, both sides in every round, and `children[3]` is still the first run of round 2, so the accept line ("W ends before round 2") is unchanged. The T2 timing runs call `ab_one.jl <case> <alg> --seed=0 --samples=60 --seconds=40 --wait=none --no-gctrial` (`--gctrial` on Metal), as `ab.jl` calls its child, and read the median from the `ABR` line. The lock, `/tmp/` privacy, timed-region and SPIN/2 checks are unchanged. sha256 `d5bbafa0…c9bf` (was `f05c5536…926f`, D-167).
  - `acceptance/p6_0v1_device_lifecycle.jl`: the `SingleDivisionFixture` builder and its `sd` helper are removed, and `:SingleDivisionFixture` leaves the `issubset` (`length(withlc) >= 3` stays). The builder list must equal the published models, which no longer include the fixture. The `FortunaMigration` builder is not part of this change: it is added when P6.5d1 merges, under the same approval. sha256 `a51cc1e4…d783` (was `d58e6b1a…d576`, D-157).
  - `acceptance/p6_3g_connectivity_vocabulary.jl`: `P63gAliasLocal`/`P63gAliasPair` use `Local()`/`ArcOrPair()`. The byte-identity list keeps "`Local()` ≡ default" and drops the `:arc_or_pair` entry, whose only other member was `ArcOrPair()` itself. Header items 7 and the base note are reworded. sha256 `c464162b…3479` (was `c612214e…aadb`, D-197).
  - `acceptance/p6_0aa_arc_or_pair_medium.jl` and `acceptance/p6_3a_topology_track.jl`: `rule = :arc_or_pair` → `rule = ArcOrPair()` (code and comments). p6_0aa_arc_or_pair_medium.jl: sha256 `0bcd74d0…cd54` (was `e930e5e9…df0f`, D-196); p6_3a_topology_track.jl: sha256 `7e6f2905…aa5c` (was `72fbfbec…e158`, D-197).
  - `acceptance/p6_0m_defects.jl`: one comment, "rule `:local`" → "rule `Local()`". sha256 `98ac8608…81b9` (was `c04ea42f…502b`, D-196).
  - `../reproductions/01_merks.jl` (the Literate page): one comment line, `rule = :arc_or_pair` → `rule = ArcOrPair()`. sha256 `632d648b…c920` (was `5e1da9a7…5940`, D-249).
- **Not frozen, updated.** `benchmark/test/p6_0bb_ab.jl` (the `islegacy` tests and the D-090 child line are gone; the mocked gate's `SequentialCPM` takes `skip_interior`; a positional `sequential` backend is an error), `test/birth_skip.jl` and `test/cell_refs.jl` (the conversions are now `ArgumentError`s, with own-layout controls), and `test/symbolic.jl`. In `test/symbolic.jl` the test model `ArcOrPair` is renamed `ArcOrPairModel`, because its body now calls `ArcOrPair()` and a model of that name would shadow the rule. Also `docs/design/AUTHORING.md` and `benchmark/README.md`, plus D-252, whose legacy-form sentences are removed (its title now reads "device runs keep it").
- **Historical, not edited.** `lib/PottsModels/reproductions/data/15/f5-2026-10-07/probe_causes.jl` writes `rule = :arc_or_pair`. It is an immutable record script that ran at its own commit; it does not run on this tree.
- **Kept, with reasons.**
  - The ModelingToolkit extension's compat guards (#14): they follow the MTK versions the package supports, not an old Potts API.
  - `CorePotts.cell_kinds`, `ownership`, `cell_generations`, `volumes` (#15): current accessors of a state. The comment that called them "the legacy `PottsSavedState` vocabulary" is reworded.
  - The 4-argument `Phases(before_mcs, after_mcs, end_mcs, at_init)` (#16): a current constructor, not an old form.
  - `ring_arcs`, `ring_cells`, `ring_medium` and `local_components`: current vocabulary (user ruling).

## D-271 The lockless block checkerboard replaces the claiming one; frozen tests follow (2026-11-05; maintainer-approved: "go ahead w the replacement, and u may repin", "drop the claims stripped arm"; under D-065 Q7, D-231, D-250)
Amended by D-332 (`CheckerboardCPM(reads = :exact | :snapshot | :live)`: `:exact`, the CPU default, runs priority rounds for every model and is exact also for wide cells; `:snapshot` and `:live` keep the lockless scheme, and for models without extra read sets they run it unchanged).

- **Why.** The lockless scheme (after Sultan et al., arXiv 2312.09317) claims nothing: per-cell totals change by atomic adds and are read live. Research note: `docs/design/research/checkerboard-kinetics.md`.
- **p6_5a_cell_refs.jl.** The negative control of section 6 built the same problem with `reads`/`claims` stripped and required it to differ from SequentialCPM. Without claims, the stripped problem is the candidate itself (light tier |t| = 1.03 against > 3.89), so the arm is dropped from the light and FULL tiers. The null and the agreement test stay.
- **Re-pins.** Recorded fingerprints, IR hashes, digests and trajectories of the old checkerboard are re-pinned to the new one (values from the PottsModels gate at 7a37a7e2, verified by rerunning each file). No SequentialCPM result changed; the fingerprint and IR-hash changes come from the codegen changes (pair-only hoisting, interior index path).
  - `p6_0af_lifecycle_followups.jl`: the three fingerprint constants (counter, other, OpenVT).
  - `p6_0ag_ode_expand_all.jl`: 36 CheckerboardCPM entries of P60AG_RESULTS (Hill, If5, ModelPop, ModelHill, ModelIf5, ModelSum16); GG and Merks in P60AG_PUBLISHED.
  - `p6_0ah_canonical_term_order.jl`: GG and Merks fingerprints.
  - `p6_0aq_acceptance_fingerprint.jl`: all 9 fingerprints.
  - `p6_0ar_neighbourhood_fingerprint.jl`: all 8 fingerprints (header comments left as history).
  - `p6_0as_sweep_validation.jl`: the 3 inline default-law fingerprints and 19 P60AS_FINGERPRINTS entries.
  - `p6_0at_relation_fingerprint.jl`: 5 published-model fingerprints.
  - `p6_0au_integral_readers.jl`: 10 fingerprints.
  - `p6_0av_mcs_duration.jl`: 7 published-model fingerprints.
  - `p6_0aw_on_copy_integral.jl`: 5 fingerprints.
  - `p6_0ax_gather_scan.jl`: 13 fingerprints.
  - `p6_0b2_link_followups.jl`: p60b2_FP_SPRING, p60b2_FP_TWO, p60b2_FP_LINKER.
  - `p6_0ba_boundary_only_reach.jl`: 2 checkerboard digests.
  - `p6_0bk2_skip_interior.jl`: the 2 SequentialCPM IR hashes (interior index path) and the 10 P60BK2_CB trajectories.
  - `p6_0bn_ode_mtkcompile.jl`: 2 CheckerboardCPM entries of P60BN_RECORDED (P60bnInputsHand).
  - `p6_0c2_canonical_followups.jl`: 7 published-model fingerprints.
  - `p6_0ca_gather_energy.jl`: GG and OpenVT fingerprints.
  - `p6_0g_kind_classes.jl`: P60G_X_PIN and 7 published fingerprints.
  - `p6_0o_abstract_system.jl`: 22 P60O_PINS entries (fp, raw, canon; n unchanged).
  - `p6_0p_cadence_fingerprint.jl`: 9 fingerprints (header comments left as history).
  - `p6_0t_integral_refresh.jl`: 7 fingerprints.
  - `p6_0v3_launch_fusion.jl`: P60V3_MERKS_DIGESTS (CPU, both T); P60V3_LAUNCHES not re-pinned.
  - `p6_0x_gather_ode_alloc.jl`: 15 CheckerboardCPM entries of p60x_RESULTS; 4 p60x_PUBLISHED fingerprints.
  - `p6_15c_openvt_table_s1.jl`: OpenVT fingerprint; CheckerboardCPM cell count (16 → 29) and digest.
  - `p6_3a_topology_track.jl`: P63A_TRACK_FINGERPRINT.
  - `p6_4a1_copy_direction.jl`: P64A1_REF_FINGERPRINT.
  - `p6_5b_convert.jl`: P65B_PLAIN_FP.
- **Assertions changed** (maintainer-approved 2026-11-05: "apply all 4").
  - `p6_0x` XRing `y > 0.9`: SequentialCPM only. Over 64 seeds either algorithm passes it in 78 % (mean y₁: checkerboard 1.31 ± 0.04, sequential 1.23 ± 0.04); seed 7 of the checkerboard gives 0.48.
  - `p6_0au` fixture margin: SequentialCPM only. The checkerboard's cell 2 holds a hot site for one MCS (MCS 10); the veto and its control still run for both algorithms.
  - `p6_0v3` launch bounds re-derived: 64 phases + model phases + one moment re-centering (Merks, OpenVT, Akeeb). Pins GG (64, 64), Wortel (64, 65), Merks (80, 95), OpenVT (66, 66), Akeeb (66, 66), as measured on ROCm.
  - `p6_0v3` device Merks: no longer bitwise equal to the CPU (device runs are not reproducible, user ruling 2026-11-04); it runs, its labels stay in range, the CPU run's cells are alive and the field is finite.
- **`p6_0bw_rocm_wait.jl` (R) on the device** (maintainer standing OK 2026-11-05: "u can change frozen tests as they make sense"): bitwise equality of save cadences cannot hold for the nondeterministic device checkerboard (Merks 2008 differed). The device check is now: the save times, the state moves, and every saved state and the unsaved end state are consistent in themselves (each cell's tracked volume equals its site count in σ), which a stale or torn copy would break. The CPU (R) check is unchanged.
- **`p6_0bw_rocm_wait.jl` (P), read-point timing** (same standing OK; maintainer 2026-11-06: "we should also make the tests more robust and less failure prone"): CI failed (P) twice at 6cdddae6 (slow reads 17, then 20 and 14 of 300; the Merks control too), with CI's suites and six RPE runs on the same CPUs; alone at that commit, also pinned to CI's GPU cores under the RPE load, it passed (0–3). The check now takes up to 3 samples of 300 and the best one counts, at the same limits (6 slow reads, 6 slow saving steps). The slow path it guards against made 12–100 % of the reads slow in every sample, so it still fails; a burst of load no longer does. `test/layouts.jl` (not frozen): its two 5 s layout bounds take the best of up to 3 calls.
- **`p6_0af_lifecycle_followups.jl` (a) on the device** (same standing OK; CI run 42162498038 failed it, OpenVT monolayer, fault after kernel 1): the run-to-run comparisons (bitwise saves, division counts) are now made on the CPU only, where the phases run inline and stay reproducible; the CPU arm still detects the Akeeb kernel-2 double count. On the device, all three runs must hand over (or not) as before, and their trackers must equal a recount from σ. Every run, CPU and device, must also count each division once: its division count equals the daughters seen in its saves (slots whose volume goes from 0 to positive, plus empty daughters; no case removes cells). A double count breaks this in a single run, so the device arm checks the Akeeb kernel-2 case again (verified exact on the CPU and on ROCm for all cases, 2026-11-06).
- **OpenVT checkerboard record** (standing OK 2026-11-05): `reproductions/data/15/checkerboard-2026-11-05/` measures the lockless scheme (T(λ = 2) = 158 against sequential 158, z_p1b −0.57, so the cycle stays 775 MCS; 0 of 102 comparison rows beyond the spread; lost cells (b) 0.28 against 0.24). The 2026-10-10 record stays as the old scheme's measurement. `15_openvt_checkerboard_page.jl` re-frozen: the record gives `phases_chain`/`phases_monolayer` instead of colour counts, and the deviations table, ablation and cause evidence (P4, P5) are required only when a row is flagged.
- **API follow-ups** (maintainer-approved 2026-11-05: "fix all 9"). The claim machinery is removed, and the users of the new CheckerboardCPM API (`region`, no `counts`, no `skip_interior`, a widened spacing in place of the footprint refusal) follow it. No shims or aliases.
  - Removed: `CPMFunction` and `DeviceFunctions` fields `claims` and `reads`; `CorePotts.no_claims`, `has_reads`, `cluster_claims`, `link_claims`, `STREAM_CLAIM_ORDER`; Potts codegen `_claims`, `_reads`, `_ref_read_codes`, `_ref_claim`, and the claims/reads comparison in `copy_step_relations`. Fingerprints do not move: the claim functions were built outside the recorded code.
  - `p6_0af_lifecycle_followups.jl`, `p6_0d_frozen_kind_mask.jl`, `p6_0v1_device_lifecycle.jl`, `p6_3b_boundary_schedule.jl`, `p6_4b1_boundary_site.jl`, `p6_5b_ownership.jl`: the `f.claims, f.reads` arguments dropped from their `CPMFunction` rebuilds.
  - `p6_0b_relationships.jl`: header only (no per-relationship claim set).
  - `p6_5a_cell_refs.jl`: section 5's claim-set testsets and `p65a_claimed` removed; the section keeps a two-hop chain run under both algorithms. Header item H rewritten.
  - `p6_5a2_ref_helpers.jl`: section 9 ("no reads or claims") removed; the device section is now 9. Header item F rewritten.
  - `p6_0bk2_skip_interior.jl`: item 5 now pins `CheckerboardCPM(; kw...)` against `P60BK2_CB` and that `CheckerboardCPM(; skip_interior = true)` is a `MethodError`; the pending/disjunction helper is removed. `P60BK2_CB` `accepted` re-pinned from −1 (uncounted) to the counts (6025, 5958, 3906, 1239, 260, 210, 208, 329, 14729, 14914); σ digests unchanged.
  - `p6_0ba_boundary_only_reach.jl`: sections 2 and 3 no longer expect the reach `ArgumentError`; they check that CheckerboardCPM runs and that the spacing `(k − 1) · minimum(base)` with `parts = 2` is at least 2. Section 1 adds that a boundary-only read leaves that spacing at 1. `p60ba_is_reach_refusal` removed.

## D-272 CI resolves dependencies from the last green run's Manifest (2026-11-06; maintainer-approved: "ok lets do this. i just want it done")

The Manifest is git-ignored (one per checkout), and the CI checkout removes it, so every run resolved every dependency afresh. New releases broke two green commits in one day (FFTA 0.3.2's `plan_rfft` and SymbolicIndexingInterface 0.3.56's `setp` error type; CI run 42162498038).

- The runner keeps the Manifest of its last green run at `~/potts-ci/Manifest.toml`. CI copies it into the checkout and runs `Pkg.resolve()`, which changes only what the Projects require. The last step copies the Manifest back; it runs only when every other step passed.
- A manual dispatch with `update_deps` resolves afresh. The step prints each version change against the lock (`.github/ci/manifest_diff.jl`), so a failure after an update names its candidates.
- The repository still has no committed Manifest (the workspace rule is unchanged). The lock was seeded from run 42175663532 (98b2e7e2, green).

## D-273 Ensembles run their trajectories at once on a device too (2026-11-06; maintainer-approved: "lets do that. i have an amd strix halo with 64gb of vram available, ensembles seem like a smart idea")

`solve(EnsembleProblem(prob), alg; backend)` without an ensemble algorithm now runs `EnsembleThreads()` on every backend; before, a device ran `EnsembleSerial()`. Each trajectory's task has its own device queue, so their kernels overlap. Nothing in the step path is shared between integrators (transfer counters are per integrator; the global `Ref`s are test switches and read-only settings), and kernels compiled inside concurrent trajectories without error.

- Measured (`benchmark/kinetics/ensemble.jl`, ROCm on the PC, CPUs 12-15/28-31, GPU shared with a test gate): the OpenVT monolayer case (b), 1400² to 1000 cells, ran at about 720 MCS/s one trajectory at a time, 1,865 MCS/s in total with 4 at once and 1,944 with 8 (an earlier probe with 8 Julia tasks: 1,750–2,240). The plateau is about 2.6× the serial rate; 4 at once take most of it. Cells lost per run (0–3) are as in single runs.
- A waiting trajectory spins on its CPU thread (`_device_wait`), so the number of Julia threads sets how many run at once and how many CPUs are busy.
- On the CPU, a `CheckerboardCPM(; threads = :auto)` trajectory of a parallel ensemble runs its phases inline (`IN_THREADED_ENSEMBLE`, a scoped value the trajectory tasks inherit): threaded phases would wait at their barriers on threads that other trajectories hold. Amended by D-343 (2026-11-27): `threads` and this rule are removed; the phase workgroups nest in the trajectory tasks.
- Untested: Metal and CUDA. Both Julia packages are expected to give each task its own queue, as AMDGPU does; not checked or run here.
- Not done: batched replicas (one launch over several replicas). Concurrent queues reach the plateau above with no change to the kernels.


## D-256 (confirmed, D-286) The field-compiler cutover: one breaking branch onto LatticeFields and LatticePDE, MTKBase only (2026-10-16; provisional — taken under the maintainer's 2026-10-16 grant, awaiting confirmation; from the user rulings of 2026-10-15 and 2026-10-16; design of record `research/field-compiler/v3-design.md`, summarized in `docs/design/cutover/DESIGN.md`; supersedes D-137 at C10; amends D-015 and D-077 G1)

- **Scope.** Today's field path (`@equations` → Expr → `CorePotts.FieldStep`, explicit Euler only) is replaced by an MTK-native lattice PDE compiler in two new MIT `lib/` packages: `LatticeFields` (numerics: `Exec`, IR, Compile, Schedule, FV, Solvers, Problems; no MTKBase, Symbolics or CorePotts dependency) and `LatticePDE` (an MTKBase discretizer: registered operators, metadata keys, BC parser, linearity table, the one MTK → IR lowering). Branch `feat/lattice-pde` from `origin/monorepo` `feb9b931`; commit sequence C0–C10 (v3 §11.2).
- **Rulings it implements.**
  1. **Direct breaking cutover** (2026-10-15): one branch, no staging, no compatibility layer, no old path, no shims. Old field code and its non-frozen tests are deleted in the switch commit (C8).
  2. **MTK-native** (2026-10-15): every user-visible symbolic object is an MTKBase variable, parameter, `Equation`, `System` or `PDESystem`; no standalone symbolic system. The IR is an internal one-way lowering target. Owned and disclosed: the System↔PDESystem coupling (S-2), the positional operator vocabulary and linearity table (S-3), BC parsing (S-5). Discrete maps use MTK's own `Shift(t, 1)`.
  3. **ModelingToolkitBase only** (2026-10-16, first set): full ModelingToolkit (AGPL) leaves every Project.toml in C1, with `PottsModelingToolkitExt` and its test. This amends D-015 (full MTK is no longer an extension) and D-077 G1: discrete components compile through MTKBase's `mtkcompile` only. PureKLU (LGPL-2.1+, through LinearSolve, a hard transitive dependency of MTKBase) remains and is named in the license section.
  4. **KA 0.10 decoupled** (2026-10-16, first set; replaces the 2026-10-15 "full 0.10 migration"): the cutover lands on KernelAbstractions 0.9.43. The bump to 0.10 is one later commit with its own A/B, frozen list B and user OK, once JumpProcesses, LinearSolve #1388, AllocCheck (LLVM 10), RecursiveArrayTools 4.5.5 and Metal 1.12 are registered (v3 §9.3–9.4). Code on the branch follows the bump-safe rules (v3 §9.1).
  5. **Container: W-lite LA** (2026-10-16, second set, ruling 2): `PottsSystem <: AbstractSystem` wraps a flattened, completed inner `System`, a `PDESystem` and the CPM payload; 15 owned methods and a 48-method generated refusal loop; no subsystem hierarchy, tab completion or `extend(W, W)`; components rebuilt by `Potts.compose`. D-159's "are AbstractSystems" wording stays.
  6. **LBM deferred past the paper** (2026-10-16, second set, ruling 1): no LBM code in the cutover or before the paper; LBM later adds its own package. The shared primitives carry nothing for it.
  7. **Budget ≈ 9.5k CTX-comparable lines** (ruling 1). v3 §2.4: cutover 8.91k, pre-paper (with FEM) 9.76k. How the cap is read is D-257 item 4. More than 15% over a v3 module cap during implementation is a stop-and-report item.
- **C0 gate (recorded).** Dry-run resolve in a scratch depot with full ModelingToolkit removed and KernelAbstractions pinned at 0.9.43, registered packages only: it resolves with no new installs (only ModelingToolkit 11.45.1, ModelingToolkitTearing 1.20.6 and StateSelection 1.11.1 leave the Manifest; no version moves), precompiles, loads Potts with AllocCheck 0.2.6, and the license scan of all 345 installed Manifest packages finds no AGPL package (the three text hits, Krylov, AMD and MutableArithmetics, are MPL-2.0, whose text names the AGPL as a Secondary License). **No `[sources]` pin commit P is needed.** Manifest saved at `research/field-compiler/build/c0-Manifest.toml`.
- **Frozen files.** No ordinary commit touches a file in `lib/PottsModels/test/frozen.toml`. Expected frozen failures and edits are listed in `docs/design/cutover/expected-frozen-diffs.toml`; edits are separate `refreeze(list-A): …` commits, approved once (v3 §11.3) before the merge.
- **Not covered by the grant.** Pushing, merging into `monorepo`/`main`, filing upstream issues, and the list-A re-freeze OK.

## D-257 (confirmed, D-286) The field-compiler cutover's open decisions, taken as v3 §14 recommends (2026-10-16; provisional — taken under the maintainer's 2026-10-16 grant, awaiting confirmation; D-256; amends D-016/D-107, D-145 ruling 4, D-051/D-075 Q5 at C10)

1. **O-2 Fingerprint.** The model fingerprint is the semantic IR after pass 2 (boundary-resolved), plus the field layout, printed as text. **Additivity invariant:** adding an op, kernel class, solver or library never bumps the IR format version. Amends D-016/D-107 at C10. If refused (R-14), the fallback is hashing the emitted Exprs and batching pass changes into rare re-freezes.
2. **O-4′ Ordering default.** Field updates run in topological order over the cross-read graph inside a group, Jacobi inside cycles, and `Sequential` only where a paper states a sequence (T-2).
3. **O-5′ Masked Dirichlet.** One rule in three forms: an explicit identity row (explicit steppers), the correction form in multigrid, and lifted-and-eliminated for Krylov. Amends D-145 ruling 4 at C10.
4. **V3-1 What the ≈ 9.5k caps.** Read as the **cutover** cap (the ruling's word): the cutover's 8.91k fits. The FEM library is held to its own 0.85k module cap. If the maintainer means the pre-paper scope, take cuts (1) Q1 Cartesian wrapper → linear and (2) host-executor edge peel → `ifelse` wrap now, and (3) LDS bottom → plain-kernel bottom only after a P3-mg rerun of PCG with that bottom.
5. **V3-3 `@potts_model` sugar under no-shims.** Keep only rewrites with no MTK meaning: kind names → codes, and `c[target]` in CPM lines. Drop `∈` and keyword-operator sugar in `@equations` (a build error prints the positional form); no `c(k + 1)`; `@boundary` stays only for `sites(pred)`.
6. **V3-4 Flip-pass schedule.** {3, 2, 1} passes, triggered by declared host-known events only; ordinary copies are not events. The alternatives (2 passes every window; a host read at an existing sync) stay as C8 fallbacks if the measurement needs them.
7. **V3-5 `Coarse(k)` default.** The global physics default changes from `All()` to `Majority` with the full owner rate. Amends D-051 and D-075 Q5 at C10. The solver hierarchy's Any fold is a correctness rule, not part of this decision.
8. **V3-6 Field-path freeze on main.** While the branch is open: no new field features and no new literal field pins on main; fixes are allowed.
9. **O-30 Upstream filing.** File the RecursiveArrayTools 4.5.5 tag request and one ModelingToolkitBase issue (F-5: an integer input indexing an array parameter under `mtkcompile(; inputs)`, plus `ShiftIndex` on space-time variables and `∈ Set`); prepare the JumpProcesses KA 0.10 fix (route A1 or A2). Drafts: `research/field-compiler/build/upstream-issues.md`. **Nothing is filed;** the coordinator or maintainer files after confirming this item.

## D-258 (confirmed, D-286) Re-freeze (list A, C3): p6_0g's equations write a kind set as `ismember` (2026-10-16; provisional — taken under the maintainer's 2026-10-16 grant, awaiting the list-A OK; D-257 item 5; amends D-237's frozen file only)

C3 makes `∈`/`∉` in `@equations` a build error that prints the positional form (D-257 item 5, V3-3): an `@equations` line is an MTK equation, where `kind ∈ Set(…)` is `false` before any term exists. `lib/PottsModels/test/acceptance/p6_0g_kind_classes.jl` wrote `D(g) ~ 0.5 * (kind ∈ endothelial)` and `D(q) ~ 0.25 * (kind ∈ endothelial)` in its two class fixtures (lines 207–208, 319–320), so both fixtures stopped building and every testset that uses them failed (15 testsets). The edit writes those four lines as `ismember(kind, endothelial)`; nothing else changes. `ismember(kind, g)` lowers to the same unrolled `|` of equalities as `kind ∈ g`, and host-side analysis (field substep bounds, ∂f/∂x) expands it to that form first, so the generated code is the same and the file's own checks (same code and fingerprint as the explicit gates, identical trajectories, ΔH self-check) hold unchanged. `∈` outside `@equations` (energies, drives, constraints, updates, links) is unchanged. The new sha256 is in `frozen.toml`. The number is provisional: the coordinator reserves it for `feat/lattice-pde`.

## D-259 (confirmed, D-286) C4: the W-lite container, as built (2026-10-16; provisional — taken under the maintainer's 2026-10-16 grant, awaiting confirmation; D-256, v3 §7.1; amends D-137 rules 1–4 and D-160's detection route; the number is provisional)

C4 replaces the mirror-field `PottsSystem` with `struct PottsSystem <: ModelingToolkitBase.AbstractSystem` holding `name`, `inner` (a complete, flat MTK `System`), `fields` (a `PDESystem` or `nothing`) and `part` (the Potts payload). MTK's accessors, `sys.x` and SymbolicIndexingInterface answer from the inner System through 15 owned methods; every other MTK operation on the container either refuses or works through those methods. Where the build differs from the design or settles a point it leaves open:

1. **`mtkcompile(::PottsSystem)` stays the CPM compile entry.** 26 frozen files call it. The refusal matrix is therefore REFUSED 80, LOUD 16, BUILT 3: `flatten`, `mtkcompile` and MTKBase's deprecated `structural_simplify`, which forwards to `mtkcompile`. The design's target was 80, 18, 1. The negative control is unchanged: without the refusal loop, exactly 10 `{true}` routes build per model. The deviation awaits the user's ruling. A BUILT route cannot drop content silently: `mtkcompile` (so also `structural_simplify`, `PottsProblem`) and `Potts.extend` first check that the model's inner System is the one its payload builds (same unknowns, equations, parameters, observed and initialization equations and initial conditions; a payload-built inner System is marked, so for those the check is an identity test) and otherwise throw an `ArgumentError` naming C9. Until C9 a model from `Potts.compose`, or a `Potts.wrap` of a hand-built System, is therefore inspectable but not compilable (on the probe models the matrix is 80/18/1).
2. **The refusal loop has 49 methods.** The design names 48. The second argument has the type `_ProblemArg` (arrays, dicts, tuples, named tuples, pairs, numbers, `nothing`, symbols, strings, characters, functions and symbolic terms), so the loop is not ambiguous with SciMLBase's or JumpProcesses' own methods; one extra method disambiguates `ODEProblem{iip, FunctionWrapperSpecialize}`. Aqua's ambiguity and piracy checks are clean.
3. **`Potts.extend(sys, base; name)` is a Potts-owned function, not an MTKBase method.** It merges the part, `bcs` and `bindings`. MTK's `extend` with a `PottsSystem` on either side is an `ArgumentError` naming `Potts.extend` and `@components` (D-039; three refusal methods besides the 15); MTK's `complete`, `compose`, `toggle_namespacing` and the metadata setters are loud on a `PottsSystem`; MTK cannot rebuild the container, because its constructor takes a private token. Potts no longer exports `complete` or `extend`.
4. **The sweep payload is metadata on the inner System** (amends D-160). Generic code detects a Potts model with `hasmetadata(Potts.inner(sys), PottsSweepSpec)`. A `CompiledPottsSystem` still answers `getmetadata` directly, from its authored model's inner System.
5. **`@observed` entries are `Equation`s** in the part and in the inner System; `ObservedEq` is deleted. Field-scope observed quantities move at C8.
6. **`Potts.compose(parent, components...; name)`** composes through MTK's `get_parent`, completes with `allow_parameter_eqs = true` (needed for component–parameter coupling equations such as `slow.r_c ~ 0.5`), and merges `fields` and `bindings`. Bindings carry `(path, name)`. A component may carry quantities, equations and bindings only; one with CPM statements is refused (C9 widens this). A nested compose equals the raw MTK reference.
7. **`@bcs` is stored and printed only** (C4 scope); lowering is C5's.
8. **The inner System skips MTK's unit check** (`checks = ModelingToolkitBase.CheckComponents`, a public name), so Potts' own unit check gives the documented `ArgumentError`.
9. **One non-public MTKBase name, `ParameterIndex`.** The owned method `is_parameter(::PottsSystem, ::ParameterIndex)` names it: MTKBase's generic method answers `is_split` of the container, which has no index cache, so the owned method forwards it to the inner System. The name is listed in the QA non-public allowlist. `get_parent` and `get_systems` are public, not exported.
10. **Lost messages.** `sys.kind` and vector-variable names give MTK's `ArgumentError`, not Potts' category message.

## D-260 (confirmed, D-286) Re-freeze (list A, C4): p6_0o pins the W-lite container (2026-10-16; provisional — taken under the maintainer's 2026-10-16 grant, awaiting the list-A OK; D-256, D-259; amends D-137 rules 1–4 as pinned by D-237's frozen file; the number is provisional)

C4 replaces the mirror-field `PottsSystem` with the W-lite container (D-259). `lib/PottsModels/test/acceptance/p6_0o_abstract_system.jl` pinned the old struct: its fields mirrored MTK's (`eqs`, `ps`, `metadata`, …), `sys.x` gave the namespaced `pr₊x`, and MTK's `complete`, `extend` and metadata setters had Potts methods. Six testsets failed (S, A metadata, N, C complete/extend/show, C lattice, E). The rewrite keeps the file an `AbstractSystem` test and its Q (Aqua), G (source scan) and P (generated code and fingerprints unchanged) sections, and both accessor testsets of A unchanged (independent oracles against `Potts.variables`/`Potts.parameters`, the ordered `[:x, :g]`, components and the discrete component `P60oNet`). S now pins the four fields, the complete flat inner System and the private-token constructor; A's metadata testset pins the route through `Potts.inner`; N pins `sys.x` as MTK's `getproperty` on the inner System, with `toggle_namespacing(Potts.inner(sys), true)` for namespaced keys; C pins `Potts.extend`, `show` and the loud MTK operations; E pins the problem refusals and MTK's `extend` with its D-039 message (naming `extend` and `@components`).

Contract changes (each a deliberate C4 change, not a weakening of a check): (1) `sys.x` is the declared symbol `x`, not `pr₊x`; the namespaced key stays valid. (2) MTK's `complete` of a `PottsSystem` is refused; `iscomplete(sys)` is `false` and `iscomplete(Potts.inner(sys))` is `true`. (3) MTK's metadata functions on the container are refused; the metadata is the inner System's. (4) MTK's `compose` with a `PottsSystem` fails inside MTK, without the D-039 message that named `compose` and `@components` (the container has no MTK constructor; `Potts.compose` is the Potts route). (5) The fields are `name`, `inner`, `fields`, `part`; the `checks` constructor takes keywords, not the old positional field list. G's field list gains `inner`, `part`, `bcs` and `bindings`. The new sha256 is in `frozen.toml`.

## D-261 (confirmed, D-286) Re-freeze (list A, C4): p6_0bs reads the inner System (2026-10-16; provisional — taken under the maintainer's 2026-10-16 grant, awaiting the list-A OK; D-256, D-259; amends D-176's frozen file only; the number is provisional)

`lib/PottsModels/test/acceptance/p6_0bs_mtk_claims.jl` called `complete(sys)` (no longer exported, and refused on a `PottsSystem`), `extend` (now `Potts.extend`), MTK's `constraints`, `hasmetadata` and `discrete_events` on the container. C1, C2, C3, C4 and C6 failed. The edit reads `Potts.inner(sys)` where the claim is about the MTK System (C1: the inner System is complete; C2: the container's accessors equal the inner System's; C3: the payload is metadata on the inner System, and its `constraints` replaces MTK's `constraints`; C6: events of the inner System are empty), qualifies `complete` of a plain MTK System as `ModelingToolkitBase.complete`, and updates the header to match. C2's quoted sentence loses "and complete": the docs (`docs/src/modelingtoolkit.md`) now say MTK's generic tools can inspect and index a model, and that the complete MTK System it wraps is `Potts.inner(sys)`; the approved-sentence regex (which ends at "can inspect") and the W wording checks are unchanged. The new sha256 is in `frozen.toml`.

## D-262 (confirmed, D-286) Re-freeze (list A, C4): p6_0bm reads the sweep payload from the inner System (2026-10-16; provisional — taken under the maintainer's 2026-10-16 grant, awaiting the list-A OK and the user's confirmation of the D-160 amendment; D-256, D-259; amends D-160; the number is provisional)

C4 keeps `PottsSweepSpec` as metadata on the complete System a `PottsSystem` wraps (D-259 item 4). `lib/PottsModels/test/acceptance/p6_0bm_hamiltonian_metadata.jl` asked `getmetadata`/`hasmetadata`/`setmetadata` of the container, and used `complete` and `extend`; seven testsets failed. The edit routes the metadata reads of a `PottsSystem` through `Potts.inner` (helper `p60bm_meta`; a `CompiledPottsSystem` still answers directly), reads the declared symbols as `sys.x` (already the complete inner System's), uses `Potts.extend`, and sets the other-key metadata on the inner System. The oracles, published-model checks and negative controls are unchanged.

**This amends D-160.** D-160's detection was "generic code, no Potts internals": `hasmetadata(sys, PottsSweepSpec)` on any system. Since C4 a `PottsSystem` refuses MTK's metadata functions, so generic code must first take the MTK System a Potts model wraps: the X helper branches on `sys isa PottsSystem` and calls the public `Potts.inner(sys)`. A `CompiledPottsSystem` and a plain `System` are asked directly as before. This is the minimal edit; the alternative (owned read-only metadata methods on the container) would add methods beyond the 15 the design pins. It needs the user's confirmation. The new sha256 is in `frozen.toml`.

## D-263 (confirmed, D-286) Re-freeze (list A, C4): p6_0bp drops the completed form (2026-10-16; provisional — taken under the maintainer's 2026-10-16 grant, awaiting the list-A OK; D-256, D-259; amends D-164's frozen file only; the number is provisional)

`lib/PottsModels/test/acceptance/p6_0bp_updates.jl` checked `updates` on four forms (plain, `complete`, `mtkcompile`, `mtkcompile(complete)`). Since C4 a `PottsSystem` already wraps a complete System and MTK's `complete` of it is refused, so eight testsets failed. The edit checks the plain and compiled forms, uses `Potts.extend`, reads events and the sweep payload from `Potts.inner(sys)`, and rebuilds the structural oracle from `sys.x`. Two testsets are renamed to match ("P6.0bp F: plain and mtkcompile agree", "P6.0bp F: an edge-scope update"). The timing oracle and the other controls are unchanged. The new sha256 is in `frozen.toml`.

## D-264 (confirmed, D-286) Re-freeze (list A, C4): mechanical container edits in seven frozen files (2026-10-16; provisional — taken under the maintainer's 2026-10-16 grant, awaiting the list-A OK; D-256, D-259; the number is provisional)

C4 moves the old `PottsSystem` fields into `getfield(sys, :part)`, stops exporting `complete` and `extend`, and stores `@observed` entries as `Equation`s. Seven frozen files used those forms and nothing else of the container; each edit is mechanical and no assertion changes meaning:
- `p6_0bv_edge_after_mcs.jl`: drop the two `mtkcompile(complete(x))` checks (the plain form is already checked); events of `Potts.inner(.sys)`.
- `p6_0bn_ode_mtkcompile.jl`, `p6_0bo_initialization.jl`: drop the `mtkcompile(complete(sys))` loop entry; `ModelingToolkitBase.complete` for a plain MTK System.
- `p6_0al_name_categories.jl`: `Potts.extend` for MTK's `extend`; `getfield(getfield(x, :part), :f)`; `Potts.lattice(x)`; `o.lhs` for `o.var`.
- `p6_0av_mcs_duration.jl`, `p6_0e2_prime_errors.jl`: `getfield(getfield(x, :part), :f)`; `Potts.lattice(x)`.
- `merks_2006_defaults.jl`: `Potts.lattice(m).dims`.
The new sha256s are in `frozen.toml`.

## D-265 (confirmed, D-286) Re-freeze (list A, C4): p6_0aj reads the statements from the payload (2026-10-16; provisional — taken under the maintainer's 2026-10-16 grant, awaiting the list-A OK; D-256, D-259; amends the file's frozen pin only; the number is provisional)

`lib/PottsModels/test/acceptance/p6_0aj_concurrent_builds.jl` collects the names each statement binds (`p60aj_binders`) by walking `getfield(sys, f)` for the old `PottsSystem` fields (`energies`, `drives`, `constraints`, `updates`, `equations`, `divisions`, `link_rules`, `observed`, `variables`, `relations`). Since C4 those fields are in the payload, so the walk threw `FieldError` while the file's top-level constants were built, and the whole file failed to load. The edit walks `getfield(getfield(sys, :part), f)`; the same statements are walked (`@observed` entries are now `Equation`s, which the walker already descends). Nothing else changes. The new sha256 is in `frozen.toml`.

## D-266 (formerly D-C6) (confirmed, D-286) The LatticePDE discretizer's implementation choices (2026-10-16; provisional — taken under the maintainer's 2026-10-16 grant, awaiting confirmation; D-256; the coordinator assigns the number at merge)

1. **Own method, not PDEBase.** `LatticeDiscretization <: SciMLBase.AbstractDiscretization` with LatticePDE's own `symbolic_discretize`. PDEBase's interface does not fit: its `parse_bcs` cannot read masked markers or per-component array bcs (R2 S-5), and its discretizer interface targets array ODEs, not a lattice IR (R2 F-2). Until the steppers land (C7a), `discretize` returns the same `CompiledField` as `symbolic_discretize`.
2. **Rate kernels.** `D(c) ~ rhs` lowers to a kernel `rate:c` that stores `rhs` in a scratch field `∂c` (the ODE right side). A stepper passes `update(kb, c, r)` and the kernel then stores the stepped value in `c` itself, so `NodeValueRule` (masked Dirichlet, identity row) applies. Maps store their right side in the field (two buffers); algebraic `K ~ expr` become `aux:K` kernels. `0 ~ rhs` is refused until the solver group lowers it (C7b). `t` is launch slot `RUNTIME_T = 1`.
3. **Arrays are one scalar field per component** (keys `u[1]`, `u[2]`). `FaceRule` and `NodeValueRule` carry no component, so per-component bcs need per-component fields; no IR change.
4. **Periodicity is per axis for every rate field** (`Program.periodic`): a periodic pair for one field and not another, or a face condition on a periodic axis, is a build error. A face with no condition has zero flux.
5. **Boundary coefficients in lattice units.** `α c + β ∂c/∂x = g` at side s of axis d becomes `FaceRule(α, s β / h_d, g)` (outward normal), the convention stated in LatticeFields `contract.jl`. Values are numbers, parameters, or a number times a parameter.
6. **Masks.** `c ~ masked(pred, v)` declares a U8 `:aux` field `mask:c` (keyed by the field, not the predicate), a `mask:c` kernel that evaluates the predicate (epoch PERSIGMA) and a `NodeValueRule`.
7. **Map offset reads use policy ZERO**: they wrap on periodic axes and read 0 outside a closed face. The user's `|I| = 0` guard and kind codes decide what an outside site means (kind 0 is then never in the set).
8. **Raw derivatives.** `Dx(Dx(c))` (Symbolics collapses it to order 2) and `Dx(K * Dx(c))` lower through the same per-axis flux primitive as `Δ` and `DivKGrad(:harmonic)`, so the IR is identical. Any other raw derivative is a build error.
9. **`Advect(Upwind1())(u, c)` is `∇⋅(u c)`** with the velocity array field `u`; a closed face carries no advective flux (inflow conditions are not lowered).
10. **Linearity table classes.** v3 §5.2's four classes are kept; `LaggedSwitch` (a `LinearLocal` term whose switch is lagged), `Advection` and `Source` (reads no field) are named separately so the solvers can treat them, matching the P3 prototype. **The rule is conservative** (coordinator, C6 review): a term is linear only when every coefficient reads constants, parameters and inputs, never an unknown field (every non-input field, aux fields included, since solve groups are not known at C6); a diffusion term's multiplier reads no field at all (`kind * Δ(c)`, `o * Δ(c)` are Other).
11. **Parameters.** Scalars take slots in sorted name order; `lattice_spacing` parameters take the grid spacing; array parameters become tables read by `at(T, k)` (`k = 0` reads 0). The `ps` `Pair` form is refused.
12. **Discrete operators.** Only `Shift(t, 1)` maps: `Shift(t, n ≠ 1)`, `Hold` and `Sample` are refused anywhere in the system, each with the `Shift(t, 1)` form in the message. A left side is `D(c(t, x…))` (time derivative), `Shift(t, 1)(c(t, x…))` or `c(t, x…)`, on the plain field read; an offset read needs a `lattice_spacing` parameter.
14. **One condition per slot.** A condition's terms sit on one face; each field has at most one condition per face, one masked condition and one initial condition (`c(0, x…) ~ value`); a Robin face with α/2 + β/h = 0 is refused.
13. **D-107.** Order independence comes from the interning builder (sorted commutative operands); operator lookups in the lowering use `===`, never a hash. Tested with salted hashes of `Δ`, `at`, `ismember`, `sin`, `cos`, `exp`.

## D-267 (formerly D-C7a) (confirmed, D-286) The explicit steppers' stability rule until the C7c disk test (2026-10-16; provisional — taken under the maintainer's 2026-10-16 grant, awaiting confirmation; D-256; the coordinator assigns the number at merge)

1. **Refuse, not warn.** v3 §6.2 falls back to a warning when the stability analysis cannot certify a step. Until the IR tangent, the interval evaluator and the §6.2 disk test land (C7c), `ExplicitEuler(; substeps = 0)` (automatic) instead **refuses** with an `ArgumentError` whenever the bound is unknown: a rate term the bound cannot see (`Other`, `Advection`, `LaggedSwitch`, an array-element coefficient), a parameter without a value, or a non-dominant coupled row (item 2). The message names `ExplicitEuler(; dt, substeps = n)`.
2. **Non-dominant `CrossLinear` rows are refused.** `dt ρ ≤ 1.8` with the Gershgorin `ρ` holds for real, dissipative spectra only; coupled rows such as `c' = a o, o' = −a c` have imaginary eigenvalues that forward Euler amplifies at any step. A rate row with `CrossLinear` terms (cross-reaction `k o` or cross-diffusion `D₂ Δ(o)`) must be diagonally dominant with a nonpositive diagonal, else automatic substeps are refused. ~~This also refuses one-way (triangular) coupling, whose spectrum is real; restricting the test to cycles of the field-coupling graph is deferred to C7c.~~ (superseded) **Amended 2026-11-05 (F3-22 review r1, user request to fix the ExplicitEuler default count for cross terms):** the test now applies to rows on a loop of cross reads only (`LatticePDE._loop_rows`); one-way coupling gets the Gershgorin bound.
3. **Indicators are evaluated, not bounded by 1.** A coefficient with kind sets or comparisons is evaluated at every 0/1 assignment of its indicators (at most 6): the largest magnitude enters `ρ`, the largest signed value the diagonal. `k (1 − χ)` is largest at χ = 0.
4. **A user count is used as given.** `substeps = n ≥ 1` skips the bound; the parameters are the user's choice. `Unstable` catches non-finite saved states only.

## D-268 (formerly D-C7a-NT) (confirmed, D-286) Number types through the simulation: the P5 role model (2026-10-16; provisional — taken under the maintainer's 2026-10-16 grant from the user requirement of 2026-10-16 ("a user should be able to easily define different types thru the simulation"); design `research/field-compiler/pass5/P5-number-types.md`; amends v3 §3.1 "remake never recompiles"; the coordinator assigns the number at merge)

1. **The state type is the only number-type keyword.** `LatticeDiscretization(; T)` builds `u0` in `T` (`Float16`, `Float32`, `Float64`, or `BigFloat` on the host; anything else is refused; default Float64 on the host, Float32 on a device). After construction `eltype(u0)` decides.
2. **Compute follows state and Duals.** The compute element type is `promote_dual(eltype(u0), eltype(p))`: Dual parameters (or a Dual `u`/`t` inside a SciML solver) promote the compute and state types; plain parameters never do (a Float32 problem with Float64 `p` stays Float32). There is no compute-type keyword.
3. **Parameters are kept as given** (any `Real` eltype, BigFloat not cut to Float64). Hoisted parameters are derived on the host in at least Float64 and rounded once to the compute type. Values that only drive a policy (substep counts, face checks) use the primal values.
4. **Time stays Float64 on the host.** Subtrees of parameters and `t` are hoisted and derived per launch on the host; only `dt` reaches the device as a runtime value in the compute type. A Dual `t` (time gradients) is accepted on the ODE path.
5. **Recompiles (amends v3 §3.1).** A value change never recompiles. A new value type (Float32 → Float64 → BigFloat) plans and emits once per problem family (cached by value type); Duals of an existing value type reuse the bodies (the host specializes, a device compiles a kernel instance on first launch).
6. **Backends.** Any Float64-based value type (Float64, Dual over Float64) is a build error on a backend without Float64, naming the fields; a non-isbits element type (BigFloat) runs on the host only.
7. **Init kernels follow the parameters** (review round 5). Every ODE variant (Dual `p`, ForwardDiff Jacobian or time gradient, another `u0` type) runs the init plan on its own store with its own parameters, and init runs again whenever the parameter vector changes (a new vector or new primal values); the owned path re-runs init on `setp`. An explicit `options.T` that differs from the state's value type is refused.

## D-269 (formerly D-C7b) (confirmed, D-286) Field solvers: level frame, Chebyshev interval, deflation, `:auto`, PCG launches, workgroups (DRAFT, provisional; 2026-10-16; C7b review round 1; number to be given by the coordinator; PG-4(a) ≤ 12 on odd periodic axes and the Float64 periodic path are user rulings)

- **Level frame (contract.jl, Conventions).** A level +1 access at offset `o` reads the parent of the fine site `x + o`, wrapped or clamped first. It is not the coarse site `parent(x) + o`. A level −1 access reads child `2(x − 1) + 1 + o`. An axis of size 1 is never coarsened, and a level that would coarsen it is refused. C5 and C6 emit no cross-level reads, so nothing that exists changes. `Coarse(k)` reads in C8 must use this frame. Test: `multilevel.jl` "level +1 reads" reads at offset +1 on a periodic axis of 5 sites. That covers the width-3 tail (fine sites 3–5 map to parent 2) and the wrap (site 5 + 1 maps to parent 1).
- **Fixed smoother interval [λ/4, λ], λ = 2.** This departs from §6.3's per-level Gershgorin interval. λ = 2 bounds D⁻¹A for every weakly diagonally dominant row, so no per-level reduction is needed. Evidence: the prototype (d0/d2) gives the same counts with fixed λ = 2 and per-level Gershgorin on 256², 512² and 42³. The C7b reviewer measured residual histories within 6% and every count equal. Only the coarsest level uses its Gershgorin interval. The rebuild computes that interval once per window (one workgroup, table `solve.gb`).
- **Constants.** The coarsest Chebyshev degree is 8 (prototype: degree 8 ≈ direct solve). The bottom covers levels of at most 4096 sites (LDS cap). Rule M weights: inside = 1, plane = 1, inherited = 1, box = ½, Any fold (`majority = false`). The prototype matches them, and ½Σ diverges (negative control).
- **Deflation (coordinator decision, review item 2).** An unanchored group (no mask, no Dirichlet face) with a constant shift s has the constant mode at eigenvalue s. Here PCG solves for the zero-mean part in `pcg.x` and carries c = mean(b)/s as a device scalar (c = 0 when s = 0). The preconditioner output is projected to zero mean. Sums of z and r join the `.rz` reductions, so deflation adds no launch per iteration. After each solve, an epilogue writes `pcg.u = x − mean(x) + c`. The stop test uses the deflated residual against ‖b‖∞ of the original right-hand side. The two residuals are equal in exact arithmetic. A field shift is not deflated.
- **`inner = :auto` is `DevicePCG` for every group.** This amends §6.3 ("Stationary V(2,2) stays for unmasked periodic groups"). Stationary V(2,2) needs 12 cycles on per256 and 20 on per300 (Float64), against budget 8. Stationary multigrid runs only when the caller asks for it.
- **Stop statuses (review round 2).** `DONE` is 0 (running), 1 (`:done`), 2 (`:floor`) or 3 (`:diverged`); a solve that stops for 2 or 3 never reports `:done`, and the sentinel names the status. Fixed-cycle solves never stop early. The normwise stop test was rejected (review round 1).
  - `:floor`: three consecutive checks fail to improve the best true residual by 10%, AND the best residual is at rounding level: `best ≤ 4·eps(T)·scale`, where `scale = max_i(|b_i| + (|A||x|)_i)` uses the stored `x` (under deflation the stored x̃, whose magnitude sets the rounding). The residual kernels (`resid`, `pcg.true`, K2) reduce `scale` into a fifth partial table, so the finishing pass now combines up to five tables; no launch is added. Measured genuine floors (Float32 per128/256/300, 3D per45, Neumann-x periodic-y, deflated and undeflated, and the log-normal-face Float32 solve below) sit at best = 0.11–0.48 ε·scale; the bound 4 leaves an 8× margin. With a bound of 64 the log-normal Float32 solve stopped at k = 29 (‖r‖/‖b‖ = 1.2, 15.5 ε·scale); with 4 it runs on to its rounding floor (k = 52, 0.037, 0.48 ε·scale). Round 1's stall-only rule stopped a still-converging Float64 solve (periodic 128², log-normal faces σ = 2, s = 1e-4) at k = 10 with ‖r‖/‖b‖ = 37; it now runs to its budget (3.6e-3 at k = 60, best ≈ 1e7 ε·scale) and ends `:budget`. A slow solve above rounding level always ends `:budget`.
  - `:diverged` (stationary multigrid only, `G.diverge`): three consecutive checks that grew AND `rn > 2·best`. Stationary V(1,1) on disk512 (diverges also on 9bc6cc80; not fixed) stops at cycle 10 (0.46 → 0.93). Negative control: stationary V(2,2) on the log-normal field grows 27 → 41 over ten cycles and then falls; it is not `:diverged`. PCG never reports it (review round 3): an SPD-preconditioned PCG cannot diverge in the A-norm, and on periodic 128² with σ = 4 log-normal faces its max-norm residual wanders between 150 and 310 (the growth rule fired at iteration 45) before it reaches 2.5 at iteration 300; that solve now ends `:budget`.
- **Float32 accuracy of the deflated solution.** `best` is the residual of the deflated iterate. The returned `pcg.u = x̃ − x̄ + c` is stored in Float32, so its true residual is limited by its own representation, with the upper bound eps(Float32)·|c|·‖A‖∞ relative to ‖b‖∞. Measured at s = 5.5e-6: per256, c = 9.1e4, bound 0.087, true residual of u 1.3e-2 (best 1.0e-4); 3D per45, c = 8.9e4, bound 0.13, true residual of u 1.2e-2 (best 1.1e-5). The componentwise backward error ‖b − Au‖∞ / max(|b| + |A||u|) is 0.15 ε and 0.10 ε. No cheap fix: the error is the storage of u, and reporting u's residual would add a reduction pass to every solve. Fully periodic groups now solve in Float64 by default (next item).
- **Number types per role: state `T` and `solver_T` (user ruling 2026-10-16 on periodic fields, confirmed; API per the user's number-types requirement and P5).** `FieldSolver(exec, op; T, solver_T = :auto)`. `T` is the state type: the inputs and the solution (`solution_key`) are always arrays of `T`, whatever the solver type; the group converts at the boundary (inputs at the state lane; `pcg.u` at the state lane under deflation, else an ungated `solve.out` epilogue into `out.u` when the types differ). `solver_T` is the solver's arithmetic and working arrays (`sv.T`): `:auto`, `Float32`, `Float64`. Lowered types are Float32 and Float64; any other (`BigFloat`, `Float16`, a Dual) is an error "number type S (role) is not lowered for this solver"; a value that is not a type is "solver_T expects :auto or a number type". Dual states take the tangent route (below), never PCG/MG. A later `precond_T` would follow the same `*_T`, `:auto` convention.
  - **`:auto` (provisional, coordinator decisions under the grant, R4–R5):** Float64 for an unanchored group in the Float32 floor regime, `s / max(face) < FLOOR_SHIFT = 0.5` (a field-valued shift or face counts as weak), when `supports(exec, Float64)`; else `T`. The floor is scale-invariant in s/face. Measured (R5, Float32 solver, faces 0.01, 1, 100 giving the same results): per256 floors at s/face ≤ 0.05 and converges at ≥ 0.1; Neumann-x/periodic-y floors at ≤ 0.2 and converges at 0.5 (5 iterations); both converge in 4 at s/face = 1. So face = 100, s = 1 now picks Float64 (Float32 floors at 4.8e-6), and face = 0.01, s = 0.1 stays Float32. The type is fixed at build: if `set_coefficients!` moves the group across the threshold, the group keeps its type (re-resolving would recompile; refusing would block sweeps) and warns once per solver, naming `solver_T`.
- **Coefficient validation.** The `CellOperator` constructor and `set_coefficients!` refuse a numeric shift < 0 (indefinite; breaks the smoother bound λ = 2), a numeric face ≤ 0 (runs to the budget at ‖r‖/‖b‖ = 1), and any non-finite numeric coefficient (shift, face, mask value, Dirichlet value). Field-valued coefficients are not checked.
  - **Capability:** `Schedule.supports(exec, ::Type{S})` (contract item 6) with the conservative default `S === Float32`; asked only when a choice depends on it (`:auto` on a floor-regime group, or an explicit non-Float32 type). On a backend without Float64 (Metal), `:auto` falls back to Float32 (the solve ends `:floor` and the sentinel names the Float32 floor), and an explicit Float64 is an error naming the type. `supports` is a hardware capability (true on CPU and ROCm), not the default-float policy; see HANDOFF §5 for the C8 wiring.
  - **Measured (CPU and ROCm):** with a Float32 state, per256, per300, 3D per45, Neumann-x/periodic-y and pure Neumann end `:done` (≤ 8, ≤ 12, ≤ 12, ≤ 12, ≤ 12 iterations) with ‖b − Au‖∞ ≤ 1e-6‖b‖∞ for the solver-precision solution; the Float32 `out.u`/`pcg.u` is that solution rounded (its own residual is bounded by its storage, item above). ROCm Float32 solves equal the host bitwise.
- **Coefficients are runtime parameters (P5 C7b-2).** The numeric `CellOperator` coefficients (faces, shift, value, Dirichlet values) are IR parameters (`coef_slots`), derived per body in the solver type, not constants: `set_coefficients!(sv, op)` swaps values with no recompile (same body functions; the result equals a fresh build bitwise) and refuses a structural change.
- **Tangent solves (P5 §3.4).** `tangent!(sv, u, coef)` returns ∂u/∂θ for one numeric coefficient by one tangent solve with the same group and `solver_T`: `A u̇ = ∂b/∂θ − (∂A/∂θ)u` with homogeneous boundary values. The right-hand side is exact, `r(θ + 1, u) − r(θ, u)`, because `A` and `b` are affine in each coefficient. It is computed on the device by three generated kernels (`tangent.r0`, `tangent.dr`, `tangent.rhs`) that reuse the working field (holding u), the scratch `d` and the right-hand side `b`, so no host loop and no extra memory; `b ← d` leaves out the boundary data of `lift` (homogeneous). Solve plans are cached per coefficient values (a public `set_coefficients!` clears the cache), so repeated tangents reuse every plan. It restores the right-hand side, the primal working field and the solution array, so warm starts stay correct with no extra solve (tested converged and not converged); `u̇` is only returned. Until the v3 §8 IR tangent pass exists, this is the derivative entry point for solver groups. Accuracy (box 64×32, Dirichlet (0, 1), s = 0.01, rtol 1e-12): ∂u/∂s vs central differences 4.0e-7; ∂u/∂g exact; faces (box with islands) ≤ 1e-5; mask value exact; periodic deflated per128 1.9e-9; negative control (primal boundary values kept) 5.2e-2. Speed (ROCm, PC, best of 5, solve from zero vs `tangent!`): disk256 Float32 4.0 vs 6.1 ms (1.55×); per256 Float32 state / Float64 solver 6.1 vs 6.5 ms (1.07×); sphere64 (64³) Float32 3.9 vs 7.0 ms (1.81×); disk256 Float64 5.2 vs 6.9 ms (1.33×); sphere64 Float64 8.5 vs 11.3 ms (1.33×). Round 6 measured 0.17–1.7 s with the former host residual loop.
- **Runtime slot 1 is the time (integration with C7a; coordinator decision under the grant).** C7a hoists every parameter subtree that reads `G.rt[TIME_SLOT]` (`Compile.TIME_SLOT = 1`) to the host and derives it at the launch's `t`. The solvers' launch-varying scalars (Chebyshev coefficients, the `tangent.rhs` flag) therefore use slots `SOLVER_RT = (TIME_SLOT + 1, TIME_SLOT + 2)`, and slot 1 of a solver launch holds 0. `check_no_time` refuses a solver program whose kernel reads the time slot (tested with a negative control), and no solver kernel is `timed`. Solver parameters are derived once with `derive(praw, zero(sv.T), 0.0)`: `c` is the solver compute type, and `t` is never read. With slots 1–2, the combined branch froze the coefficients at t = 0 and raised iteration counts; all gate counts are back at the reference.
- **PCG at 15 launches per iteration.** K2 writes `x + αp` to the other buffer of `pcg.x` and computes the true residual b − A(x + αp) from the stencil points. So N-13's true residual is checked on every iteration, not every 10, at no extra launch. An iteration is K1, α, K2, the V(2,2) preconditioner (11 launches at 42³) and one finishing pass: 15, the §6.3 figure (was 18). `DevicePCG.recompute` is removed. Float64 counts are unchanged.
- **Workgroup launches (contract item 5).** Reductions, the finishing pass, the bottom and the Gershgorin pass are workgroups of 256 items. They run in barrier-separated phases over workgroup memory: `body(ph, g, t, lds, S, P, G)`. Reductions use coalesced sites and a halving tree in fixed order. The run is deterministic: items run backwards give the same bits. Exec (C7a) implements this form (`Schedule.workgroups!`, `Schedule.host_workgroups!`).
- **Measured (PG-4).** Float64 counts equal the reference on all 25 cases. Under `:auto`, Float32 PCG equals Float64 on all 23 non-periodic cases (≤ 8, and 9 on 512² at s = 5.5e-6). per256: 8 (Float64, deflated). per300: 11 (Float64, deflated; 12 undeflated). 3D per45 (odd periodic axes): 12 (Float64, deflated and undeflated). **User ruling (2026-10-16, confirmed): PG-4(a) accepts ≤ 12 PCG iterations on odd periodic axes**; they are hard tests `≤ 12`, and 8 stays the bound elsewhere. In Float32, per256 and per300 at s = 5.5e-6 reach `:floor` at a best ‖r‖∞/‖b‖∞ of 1.0e-4 and 4.8e-4 (in 10 and 11 iterations). The stored zero-mean part has ‖x̃‖∞ ≈ 1e3, so ε‖A‖‖x̃‖ is above 1e-6. Even s = 0.022 floors near 3e-6 in Float32.
- **Pending.** PG-5 time and the Jiang launches per MCS need the C7a device path. The coordinator runs them on the PC.

## D-270 (formerly D-C8) (confirmed, D-286) The switch: Potts fields on the field compiler (2026-10-17; provisional — taken under the maintainer's 2026-10-16 grant, awaiting confirmation; D-256, v3 §11.2 C8; the coordinator assigns the number at merge)

1. **`ExplicitEuler(; substeps, lower)` stays Potts' field solver.** The substep count is the smallest `n` with `mcs_duration/n · ρ ≤ 1.8`, `ρ` LatticePDE's `stability_bound` at the current parameters (D-267); an explicit `n` is a minimum, also when the bound cannot see every term: the count is then `max(n, ⌈mcs_duration · ρ_seen / 1.8⌉)`, `ρ_seen` the Gershgorin bound of the terms it sees (`LatticePDE.bound_parts`; diffusion at least; an `ifelse` switch whose condition reads no field, such as Merks' `t ≥ t_relax` gate, is bounded arm by arm: each choice of a row's arms is its own row for the bound and the dominance test, so a decaying arm never certifies a rotation in the other, review round 2), with one warning at build naming the terms it does not cover; `lower` is a `max(v, lower)` in the update of every substep.
2. **One program per solver group.** Fields with equal solvers (canonical form) are one LatticeFields program: topological order inside it, Jacobi inside a strongly connected set (v3 §6.1). A field of another group is read from its own array, as the old path read it.
3. **Hexagonal and domain fields, as on the old path.** A hexagonal lattice is a `Grid(dims; geometry = HEX)`: LatticePDE lowers `Δ(c)` to `2/(3h²) Σ (cₙ − c)` over the six axial neighbors. A neighbor outside a closed face, or outside the domain, reads the site. Only `Δ` is defined; face conditions are refused (as before). An irregular `domain` is the Bool input `domain__in`, written by the fill phase from the lattice's mask (`LatticeDiscretization(…; domain)`). The fields live in the domain: outside sites keep their value, and their masked conditions do not hold. Reads across the edge are zero flux (`DomainEdgeRule`, now applied from either side). Box faces keep their face rules. Tests: `test/fields.jl` checks MCS by MCS against a hand port of the old Laplacian (≤ 1e-14), and also checks conservation, the program's six hexagonal offsets and Δ|x|² = 4. Restored: `test/symbolic.jl` (DiskSorting, Sorting3D and HexSorting with fields) and `test/gpu.jl`. Against lp-int, hex, disk and 3D-domain models give the same σ, and their fields differ by ≤ 1.1e-16, for 6–10 MCS with both sweeps. The `hex.jl` port is the offsets check in `test/fields.jl`; CorePotts has no LatticePDE.
4. **CPM terms are filled inputs.** Every CPM read in a field equation (a gather, a cell read, a fold) is a site array (`fieldN__in`) that one site phase fills once per MCS, before the field phases; `kind` is the input `kind__in`. An `ifelse` of CPM reads only is filled whole, so the fill evaluates only the taken branch (Fortuna's neighbor fold runs on lamellipodium sites only, as before). `rand()` in a field rate or boundary is refused: the field compiler steps with no draws (draw in a site update and read the variable). A field read inside a CPM read is refused.
5. **`mcs` is `t`** in a field equation, constant over the substeps of an MCS and over the passes of a sub-MCS repeat.
6. **No automatic count without a bound.** A rate whose bound the Gershgorin analysis cannot see needs `substeps = n`, else `PottsProblem` throws an `ArgumentError` naming the fields and the terms: kind tables (`at(D, kind)`), `÷`, reactions nonlinear in the field (`max(o − o_T, 0)`), and a site-varying diffusion multiplier (`ismember(kind, g) * Δ(c)`, which is not `∇⋅(D∇c)`). So is a coupled rate (another field's value or Laplacian) whose Jacobian row is not diagonally dominant: with no count, `PottsProblem` throws naming the coupled fields; it never runs silently at one substep (review B1). With an explicit count, item 1's minimum applies. The old path bounded tables by their largest entry and counted indicators as 1; this is a regression for those models (all paper models pass an explicit count). A negative diffusion coefficient is refused (an `ArgumentError` at build, or at the next MCS after a parameter change), where the old path warned. Hits: no paper model (Merks `substeps = 15`, Fortuna `substeps = 1`); tests `test/audit.jl` (AuditNonlinearField, AuditBoundedField, AuditIntDivField, AuditCrossField, AuditCrossLinear: the refusal, the minimum, the warning) and `test/mtk_native.jl` (`ismember·Δ`, an explicit count).
7. **Boundary values** are a number, a parameter, or a number times a parameter (LatticePDE `FaceRule`, D-266 item 5).
8. **The at-init clamp** of a masked condition is one substep of length zero (each masked site takes its value; every other site keeps its own), so `lower` also clips at init. A restored state (`init(…; checkpoint)`, `anneal`) skips it (D-145). The clamp reads the step's launches with its own count (one) and length (zero) at the call; the shared binding always holds the step's count and length, so a clamp after a parameter change (`reinit!`) never leaves the step at one substep of length zero (review B3).
9. **Launch state lives in the run context, not in `CPMState`.** Each field phase binds a `LatticeFields.Problems.FieldStore` over the state's own site arrays when the integrator is created (`CorePotts.phase_context`); the bound launches sit in the trajectory's `ctx` behind an untyped reference (`CorePotts.FieldHandle`; adapted to `nothing` in kernels, so the context's type carries no host Float64) and are rebound when the phase's own parameters or tables (by value) or the state arrays change (a cold host path behind an inference barrier; another parameter, such as the temperature, rebinds nothing, and unchanged device tables are reused). `CPMState` keeps plain arrays, so checkpoints, `remake`, ensembles and device transfer are unchanged. Tests (`test/fields.jl`, "the field state is never lost"): a checkpoint written mid-run, restored and continued, `reinit!`, `remake`, `deepcopy` of the integrator and an ensemble each equal the uninterrupted run bitwise (σ and fields), with a negative control; `test/gpu.jl`: a `deepcopy` taken on ROCm before the first step, while the field compile task is still pending, and the original each equal the plain run. **Deviates from v3's C8 row ("FieldStore in CPMState").**
10. **`Potts.fields(sys)`** (the `PDESystem`) is filled by `mtkcompile`, not at `@potts_model` time.
11. **Number types per role (P5 C3/4-2).** `PottsProblem(…; backend)` takes the backend; `T` defaults to `LatticeFields.Exec.default_float(backend)` (Float64 with no backend, Float32 on a device). A field declared `c(field) = …, [lattice_storage = Float16]` is stored in Float16 and computed in `T` (LatticePDE reads the `LatticeStorage` metadata); any other `lattice_storage` value, or one on a non-field variable, is an `ArgumentError`. Tests: `test/fields.jl` ("number types per role": Float16 storage against an FTCS oracle at 5e-3, a Float64 control, the backend default).
12. **The field-solver set is one constant**, `Potts._FIELD_SOLVERS = (ExplicitEuler,)`; resolution and error messages read it. No implicit stepper exists before C7c, so the set holds `ExplicitEuler` only. **Deviates from v3's C8 row ("solver resolution widened"): widened in structure, not in content.**
13. **Checkpoint format 2.** `PottsCheckpoint` gains `format` (`CorePotts.CHECKPOINT_FORMAT = 2`); `init` refuses another format and `load_checkpoint` names a file that does not deserialize (a pre-cutover checkpoint) instead of returning garbage. An old-path FULL run finishes on its own SHA (v3 §11.3 item 6).
14. **Sub-MCS repeat** (`@schedule repeat(n, sweep(fraction = 1//n), …)`, `CorePotts.Repeat`). The listed phases run `n` times per MCS; pass `j` sweeps attempts `(j−1)·N÷n+1 : j·N÷n` (`SequentialCPM`, their own draws) or color passes `(j−1)·C÷n+1 : j·C÷n` of the MCS's color order (`CheckerboardCPM`, `n` must divide `C`), so with nothing between the passes the copies equal one plain sweep exactly. `skip_interior = true` (geometric skips) is refused. A repeat may hold the sweep, `fields`, `after_mcs`, `operators` and `@convert` passes (not `before_mcs`, `components`, `lifecycle`, `end_mcs`); fields inside step `mcs_duration/n` per pass. The repeat enters the fingerprint.
15. **Capability and policy are separate (P5 C2-1, C2-2).** `Exec.supports(backend, T)` is the hardware capability (KA's `supports_float64`: true on CPU, ROCm, CUDA; false on Metal); `Exec.default_float(backend)` is the policy (Float64 on the host, Float32 on a device). `Schedule.supports(::KA.Backend, S)` forwards to the capability, so `solver_T = :auto` keeps Float64 on ROCm; `_device_law` and the state-type defaults use the policy. A `KA.Backend` is a solver executor (`Solvers.alloc`, `fetch`, `launch!`).
16. **CPM parameters are plain numbers (P5 C3/4-1).** A value that does not convert to the problem's `T` (a Dual) is an `ArgumentError` naming the parameter and the reason.
17. **`Δ` is a field operator only.** `Δ(c)` outside a field equation (`@observed`, updates) is refused with a named error; the old path lowered it there with the field's faces.

## D-303 (formerly D-C8-R1) (confirmed, D-286) Re-freeze (list A, C8): p6_0v3 builds its field fixture from site phases (2026-10-17; provisional — taken under the maintainer's 2026-10-16 grant, awaiting the list-A OK; D-256, D-270; the number is provisional)

`lib/PottsModels/test/acceptance/p6_0v3_launch_fusion.jl` built its CorePotts-level field fixture with `CorePotts.FieldStep`, which C8 deletes. The edit writes each substep as a `SitePhase` (`P60v3FieldSubstep`: explicit Euler of length `1/N` into `c__next`, clipped below at 0) followed by a `CopyPhase` back: the same operations in the same order, so the bitwise oracles (`p60v3_field_oracle`, CPU and device) are unchanged and still pass. The Merks digests (`P60V3_MERKS_DIGESTS`) keep the σ digest; the field digest is re-pinned: the field compiler's update orders the floating-point operations differently. Measured on the PC (6 MCS, seed 7, CheckerboardCPM): σ identical; max |Δc| 6.9e-18 (Float64) and 3.7e-9 (Float32) against the old path, with max c 0.029. The device test still checks CPU = device bitwise. The new sha256 is in `frozen.toml`.

## D-304 (formerly D-C8-R2) (confirmed, D-286) Re-freeze (list A, C8): p6_3b's oracle is written by hand (2026-10-17; provisional — taken under the maintainer's 2026-10-16 grant, awaiting the list-A OK; D-256, D-270; the number is provisional)

`lib/PottsModels/test/acceptance/p6_3b_boundary_schedule.jl` built its controls' oracle from `CorePotts.laplacian(…; bc)` and `CorePotts.FieldStep`, both deleted by C8. The edit writes the same oracle by hand: `p63b_hand_lap` is the 5-point Laplacian (h = 1) with the ghost `2v − c_i` across a `Dirichlet(v)` face and `c_i` across a zero-flux face; `p63b_hand_substep` is one explicit Euler substep into `c__next` (a `SitePhase`) and a `CopyPhase` back. Substep counts, lengths, sources and the clamp ring are unchanged; the assertions compare the model against this oracle as before. The new sha256 is in `frozen.toml`.

## D-305 (formerly D-C8-R3) (confirmed, D-286) Re-freeze (list A, C8): p6_5c's substep controls read the live count (2026-10-17; provisional — taken under the maintainer's 2026-10-16 grant, awaiting the list-A OK; D-256, D-270; the number is provisional)

`lib/PottsModels/test/acceptance/p6_5c_predicate_source.jl` had two control lines calling `CorePotts.stable_substeps`, deleted by C8 (the count now comes from LatticePDE's `stability_bound`, D-270 item 1). The edit asserts the count the model actually runs with: `p65cb_live_n(; p)` builds the fixture with `ExplicitEuler()` (the automatic count) at the testset's parameters, creates an integrator and reads the substep count of its field runtime (`CorePotts._runtime(ctx.__fields1).n`); the expected value stays 1 (D_F = 1/16, k_d = 0.5; and Fortuna's D_F = 1e-4, k_d = k_s = 0.9). Unlike a constant expression this fails if the bound or its wiring changes (D-048). The new sha256 is in `frozen.toml`.

## D-306 (formerly D-C8-R4) (confirmed, D-286) Re-freeze (list A, C8): p6_0y re-pins two bit-pattern pins (2026-10-17; provisional — taken under the maintainer's 2026-10-16 grant, awaiting the list-A OK; D-256, D-270; the number is provisional)

`lib/PottsModels/test/acceptance/p6_0y_stable_substeps.jl` pins the bit patterns of a diffused field (`p60y_bits(us[end]) == bits`, three cases) and of Merks' field (`p60y_MERKS_BITS`). The field compiler evaluates the same explicit Euler update with another operation order, so the last bits move. The edit re-pins both, with the reason in a comment: every changed word moves by exactly 1 ulp (relative change ≤ 2e-16; 9 of 24 words in the three cases, 3 of 8 in Merks). The file's FTCS oracle (rtol 1e-13), its substep-count assertions and its controls are unchanged, and the pins still detect any later roundoff-level change. Recorded on the PC from lp/c8. The new sha256 is in `frozen.toml`.

## D-307 (formerly D-C8-R5) (confirmed, D-286) Re-freeze (list A, C8): fingerprints of field models (2026-10-17; provisional — taken under the maintainer's 2026-10-16 grant, awaiting the list-A OK; D-256, D-270; the number is provisional)

The problem fingerprint hashes the generated code. C8 replaces the field code of every model with fields (filled CPM inputs, `FieldPhase`, the `PDESystem`), so these fingerprints change and nothing else: Merks' `0xe51b575884b86e8d` → `0xd89dd8d35e4384c8` (p6_0ag, ah, aq, as, at, au, av, ax, c2, g, p, t, x, o); `P60G_X_PIN` (p6_0g) → `0xcaa274201d432e7d`; p6_0o's five rows (Merks Float32/Float64, contact-inhibited Float32/Float64, the fixture field) with their `raw`/`canon` text hashes; p6_0av's `"field md = 0.5"` → `0xf0609cefa9b93632`. Fingerprints of models without fields are unchanged in every file (checked by the same runs). Each value was recorded on the PC from lp/c8. The new sha256 values are in `frozen.toml`.

## D-308 (formerly D-C8-R6) (confirmed, D-286) Re-freeze (list A, C8): p6_0bk2's IR pins (D-250 AUTO) (2026-10-17; provisional — taken under the maintainer's 2026-10-16 grant, awaiting the list-A OK; D-256, D-270; the number is provisional)

`lib/PottsModels/test/acceptance/p6_0bk2_skip_interior.jl` pins the sha256 of the sweep's code (`"GG 72²"`, `"cubes 16³"`). C8's sub-MCS repeat (D-270 item 14) gives the sweeps a pass argument: the loop runs over the pass's attempt or color range, `(1, 1)` for a whole MCS. The IR text changes; the trajectories do not (the repeat oracle in `test/fields.jl` checks split = plain). Re-pinned under D-250 AUTO (declared `String` pins only): `a390240e…e3e0` and `7ba4a1c4…e5bc`, recorded on the PC from lp/c8. The new sha256 is in `frozen.toml`.

## D-309 (formerly D-C9-R1) (confirmed, D-286) Re-freeze (list A, C9): p6_0bk2's IR pins (D-250 AUTO) (2026-10-17; provisional — taken under the maintainer's 2026-10-16 grant, extended overnight; D-256, D-C9; the number is provisional)

`lib/PottsModels/test/acceptance/p6_0bk2_skip_interior.jl` pins the sha256 of the printed typed IR of `sequential_mcs!` (`"GG 72²"`, `"cubes 16³"`). C9 gives the parameter object a second type parameter, the names of its computed parameters (`PottsParameters{NT, D}`, so SciMLStructures can leave them out of its portions; D-C9 item 5). The printed IR changes in exactly one place, the argument type `…}}` → `…}, ()}`, measured on the PC by diffing the IR text of lp/c8 against lp/c9 (both cases: a single insertion of `, ()`). Nothing else in the code changes. Re-pinned under D-250 AUTO (declared `String` pins only): `d1f7ef6e…d11e` and `7dc82291…2789`, recorded on the PC from lp/c9. The new sha256 is in `frozen.toml`.

## D-310 (formerly D-F2-2) Component bindings of parameters build (2026-10-22, F2-14, FE-18; list-A edit of p6_0u approved by the user 2026-10-22; amends D-133)

A component's ModelingToolkit binding that reads only the component's parameters is evaluated by Potts: `k2 = 2k` (and chains, and a discrete `s2 = !s`) is the computed parameter `comp₊k2` (read-only under D-312), and an initial value of parameters (`y(t) = 2k`, `initial_conditions = [y => 2k]`) is the variable's default. D-133's rejection stays for a binding that reads an unknown (`y(t) = 2z`, a discrete `X(t) = !Y`), naming the component. `lib/PottsModels/test/acceptance/p6_0u_components_gaps.jl` part 2 flips its four parameter-binding cases (`:161`, `:167`, `:174`, `:194`) from "rejected" to "builds" with their values (y₀ = 0.6, `comp7₊k2 = 0.6` read-only, `net7₊s2 = true`) in both scopes, keeps the two unknown-binding rejections, and retitles the testset and its header item. The new sha256 is in `frozen.toml`.

## D-311 (formerly D-F2-R1) Re-freeze (list A, F2-05): p6_0c's field solver has a default (2026-10-20; list-A edit approved by the user 2026-10-19, F2 design Q1/Q3, extended by ruling R-F2a 2026-10-20; amends D-075 and the D-098 pin of the file)

`PottsProblem` no longer requires `field_solver` when the model has a field: the default is `ExplicitEuler()`, explicit Euler with the automatic substep count from the stability bound and no clip (F2 design §2.4, Q3). A default resolves, groups and fingerprints alike with the same solver given explicitly (the canonical string is the resolved solver's). D-075's "no default: a silent default would replace a paper's scheme" is amended: a published model's docstring still gives the paper's value, and the bound keeps the default stable. A `field_solver` given to a model with no field is still an error (PO07).

`lib/PottsModels/test/acceptance/p6_0c_solver_placement.jl:196–201` flips its two "`field_solver` required" assertions, the `solvers =`-only case included: each problem now builds with the default, and its fingerprint equals the one with `field_solver = ExplicitEuler()` given. The no-field rejection (`:206–209`) is unchanged. Ruling R-F2a (2026-10-20) extends the edit to `:273–276`: the bare Merks problem builds with the default, and its fingerprint equals the one with `field_solver = ExplicitEuler()`; the Merks runs with its paper solver that follow stay as they are. The same edit updates the header comment (semantics item 2: the stale lines `:9–11`, and `:12–14` rewrapped with no change of wording) and the testset titles at `:195` and `:273`, which described the requirement. The new sha256 is in `frozen.toml`.

## D-312 (formerly D-F2-1) Computed parameters are read-only and follow their inputs (2026-10-19, F2-15; user ruling Q2, confirmations and list-A OK 2026-10-20; amends D-112, D-115, D-116, D-117)

- **Rule.** A parameter whose declared default is an expression of other parameters (a scalar, a kind table with expression entries, or a component binding) is computed. As in ModelingToolkit, it is not a parameter for SymbolicIndexingInterface (`is_parameter` false, `is_observed` true). Reads work everywhere (`getp`, `integ.ps[k2]`, `sol.ps[k2]`).
- **Writes are refused.** Any write of it is an `ArgumentError` that names its expression and its base inputs, and nothing is set: an operating-point entry, `remake` pairs, `Dict` or NamedTuple, `setp`, `setsym`, `integ.ps[x] = v`, `remake_buffer` and `discretize(…; p)`. A list naming it is refused whole.
- **Derivation.** After every write of base parameters, every computed value is derived again from the base values, along chains. A whole parameter object given to `remake` contributes its base values, and its computed values are derived again (D-115 amended: a checkpoint restores bitwise; a hand-edited object gets consistent values). `SciMLStructures`' `Tunable` holds base parameters only; `replace` and `repack` derive again.
- **Fixed values.** A constructor keyword (`Model(; k2 = 3.0)`) redeclares the default as a number, so the parameter becomes a base parameter (a new parameter type, one more compile).
- **One implementation.** Both front ends evaluate computed values through one compiled function, `LatticePDE.derivation`, with D-117's evaluation rules. Front end B keeps computed parameters as parameter slots (they were folded into the equations, F1 item 4), so a face or mask value may read one.
- **Consequences.** D-112's "an explicit value survives unrelated changes" is withdrawn: such a value can no longer be given. D-116's `setsym` list rule holds for base parameters. D-117's evaluation rules are unchanged.
- **Frozen.** `p6_0ak_explicit_parameters.jl`, `p6_0an_remake_namedtuple.jl`, `p6_0ao_computed_defaults.jl` and `p6_0ap_setter_loose_ends.jl` are edited under list A (user OK 2026-10-20), and `p6_0ab_api_defects.jl` defect 1 (user OK 2026-10-22: the explicit table is given by the constructor keyword, and its write is refused): writes of computed parameters assert the refusal, the re-derivation and chain cases stay, the fixed values use the constructor keyword, and p6_0ao's evaluation values stay as the derivation's oracle. `p6_0am` is unchanged.

## D-313 (formerly D-F3-R1) Aux-only field models build; re-freeze (list A, F3-00): p6_0bn's `P60bnFieldAlg` (2026-10-23; user ruling 2026-10-23 with the list-A OK; F3 design §3.12)

A model whose only fields are aux fields (`K ~ rhs`, no `D(c) ~ …` and no map) builds. Its field system is one group with no state and no substep: the field phase evaluates the aux fields once per MCS in its place in the schedule (in pass 1 of a sub-MCS `repeat`, as a map), and once at init, so the first sweep reads `rhs`, not the declared value. Clock reads take the window's start. A `field_solver` given to such a model is still an error (PO07); the message names the aux fields. Front end B matches: a `PDESystem` of aux equations only is evaluated once per window (`problem = :auto` takes the owned path), and the aux fields of any system are evaluated at each save, before the copy, and at each `integ[K]` read, so `sol[K]` and `integ[K]` give `rhs` of the state at that time. This replaces the F2-10 refusal ("… the model steps no field, so it would never be computed").

`lib/PottsModels/test/acceptance/p6_0bn_ode_mtkcompile.jl:559` flips `P60bnFieldAlg` (`cfield ~ 1.0`) from "rejected, algebraic, `cfield`" to "builds, `cfield = 1.0` at every site after one MCS". The other six rejections of the testset are unchanged. The new sha256 is in `frozen.toml`.

## D-314 (formerly D-F3-R2) Re-freeze (list A, F3-21b): p6_0af's positional `PottsProblem` takes `tangent` (2026-11-05; user ruling 2026-11-05)

F3-21b added the field `tangent` to `CorePotts.PottsProblem` (the parameters with derivative parts of a differentiated run). `lib/PottsModels/test/acceptance/p6_0af_lifecycle_followups.jl:150` (`p60af_unfuse`) builds a `PottsProblem` positionally from another one, so it passes `prob.tangent` as the 14th argument. No assertion changes. The batch-end gate at aa3b081f found the break (pm2 17, GPU 25 errors, all in this file); F3-21b's gate ran GROUP=Potts only. No 13-argument method was added (no back-compat shims). The new sha256 is in `frozen.toml`.

## D-315 (formerly D-F3-1) Coupled steady groups may wait on the GPU once per dot product: a D-101 exception (2026-11-01, F3-12d; user ruling 2026-11-01; amends D-101 for coupled steady groups only)

A coupled steady group (F3-12d) solves its fields together with Krylov.jl's restarted flexible GMRES (`fgmres!`). Krylov.jl keeps the Hessenberg matrix, the Givens rotations and the stopping test on the host, so on a GPU every dot product of the solve is one wait for its value (`j + 1` at iteration `j` of a cycle: about 190 per window for the strong q1 pair at 128²). The user ruled (2026-11-01) that this is allowed for coupled steady groups only: a `QuasiSteady` group whose rows read one another (or given `inner = DeviceGMRES(…)`), and a steady start of one. The time steppers do not take `DeviceGMRES` (r1, user ruling 2026-11-03: it was slower than the default inner in every case measured, Merks-like 2D and Jiang-like 3D, CPU and ROCm, BE/CN/BDF2), so a default run never waits. Every other field path keeps D-101 (no GPU wait in a quiet MCS), and the D-101 frozen acceptance (`p6_0v3_launch_fusion.jl`) is unchanged: its gate models have no coupled group.

- **Determinism kept.** The vectors are a `CoupledVector` of ours, whose `kdot` and `knorm` are fixed-order block reductions (no BLAS, no atomics), so a run repeats bit for bit and ROCm equals the CPU host form bit for bit (Float32 and Float64; plain `ROCVector` with rocBLAS repeats on one backend but differs from the CPU by 1e-15 to 1e-7).
- **Evidence.** The package evaluation is in the F3 design note, §5 F3-12d. On ROCm, a warm window of the strong q1 pair takes 47.9 ms at 128² in Float32 and 65.3 ms in Float64, against 73.5 and 90.2 ms for the hand-written device-resident FGMRES that never waited. At 512² the times are 159 ms and 211 ms, against 283 and 428 ms. The hand-written solver is removed (one solver).
- **Docs.** `DeviceGMRES`, `QuasiSteady` and the equations manual tell users that a coupled steady group adds GPU waits.

## D-316 (formerly D-F4-1) Recursion over callback and group tuples: an INTERNALS §5 exception (2026-11-08, F4-05; user ruling 2026-11-08)

INTERNALS §5 forbids recursion over heterogeneous tuples. The owned field integrator (F4-05) walks its callback tuple by recursion: user callbacks merged with the built-in ones (`ClockTick`, `MaskSync`, the mask-switch callbacks). The group runtime already walks its group tuple the same way (`_advance_all`). The user ruled (2026-11-08) that both are allowed, after the compile cost was measured. Every other heterogeneous tuple keeps the rule.

- **Evidence.** The measurement is in `~/lpwork/f4b2-rev2/cbscale/out.txt` on the PC (B ExplicitEuler model, fresh process, two passes). First init plus one step with the recursive walk matches the untyped-vector loop it replaced within 0.03 s at every count of user callbacks from 0 to 16. Both grow by about 0.4 s from 0 to 16 callbacks, most of it at the first callback. Warm `step!` allocates 32 B with two or more callbacks (0 B with at most one), against 240 B with one callback and 33–48 KB with two or more for the vector loop. `_advance_all` costs about 0.08 s of first init per extra group (0.66, 0.74 and 0.82 s for 1, 2 and 4 groups).
- **Scope.** Callback tuples of the field integrator and group tuples of the group runtime. A new use elsewhere needs its own measurement and ruling.

## D-317 (formerly D-F4-2) One field front end: the MTK PDESystem (B); A's field syntax is removed (2026-11-09; user ruling 2026-11-09; supersedes the two-front-end parity of no-privileged-paths for fields)

Potts.jl keeps one field front end, the ModelingToolkit `PDESystem` path through LatticePDE (B). A's field surface is removed with no deprecations or aliases: the field lines of `@equations`, `@boundary` and `@bcs`. A model couples a `PDESystem` through `Potts.couple(model, pdesys; inputs)` or `@fields pdesys (bindings...)` inside `@potts_model`. Cell reads such as `volume[owner]` and `kind == endothelial` are bound in the coupling, so the `PDESystem` sees only plain input fields. `@equations` stays for cell and model ODEs.

- **Why.** Keeping A and B equal had become most of the field work: about 21 of 72 feature commits since C9 were parity, and divergence caused four silent wrong results (research/front-end-consolidation.md).
- **Plan.** F4-B1..B6 in research/field-compiler/f4/F4-design.md §11 (design: research/front-end-b-only.md). The frozen PottsModels tests are respelled in one commit under the standing frozen-edit OK. Any fingerprint re-pin needs the user's OK.
- **D-159 still holds.** The fields are declared in ModelingToolkit and compiled by LatticePDE; MTK does not step them.

## D-318 (formerly D-F4-3) No `Base.in` method for symbolic membership (2026-11-09; user ruling 2026-11-09)

In Symbolics 7.45.0 and 7.48.0 (Julia 1.12.6), `k ∈ Set([1, 2])` is `false` before any symbolic term exists, so `3k * (k ∈ Set([1, 2]))` is `0`: the term is deleted silently and no validation can see it. `k ∈ (1, 2)` is an interval domain pairing (`VarDomainPairing`), not membership; inside an equation it fails to build. `k ∈ [1, 2]` stays a symbolic `in` term. LatticePDE does not define `Base.in(::Num, ::AbstractSet)` to catch this, because that is type piracy. Instead:

- the hazard is reported upstream as JuliaSymbolics/Symbolics.jl#2126 (issue only; text in research/symbolics-in-set-issue.md);
- the coupling (F4-B2) binds kind tests, so a coupled `PDESystem` sees 0/1 input fields and never a symbolic `kind`;
- the LatticePDE docs warn about `∈ Set(…)` and `∈ (a, b)` and point to `ismember`, citing the issue.

## D-319 (formerly D-F4-R1) Re-freeze (F4-B5): the frozen PottsModels field tests are respelled in front end B (2026-11-10; standing frozen-edit OK 2026-11-05; D-317)

Spelling only, except the assertion changes in p6_0bs, p6_0e2 and p6_3b listed below. Each field that a frozen PottsModels test declared with A's field lines (`@equations D(c) ~ …`, `@boundary`) is now a plain MTK `PDESystem`, coupled with `@fields`. Each CPM read of the old rate (`kind == A`, `volume[owner]`, a neighbor fold, a model parameter) is an input bound at the `@fields` line, so the coupled model has the same equations as before. `Dirichlet(v)` on a face is `c(t, 0, y) ~ v`, `NoFlux()` is no condition, and `sites(pred) => Dirichlet(v)` is `c ~ masked(mask, v)` with `mask` bound to `pred`. Parameters and variables keep their names, defaults and order. No tolerance, pin or run length changes, and no assertion changes other than those listed below. The pinned fingerprints (p6_0av "field md = 0.5" and "MerksVasculogenesis", p6_0o "fixture field" and the Merks entries, p6_0g `P60gX`, p6_5c `P65cbNoField`) hold, and each file passes at the F4-B5 commit. The new sha256 values are in `frozen.toml`. The files, all in `lib/PottsModels/test/acceptance/`:

- `p6_0av_mcs_duration.jl`: `P60avField`.
- `p6_0bn_ode_mtkcompile.jl`: `P60bnFieldAlg`, the aux field `cfield ~ 1.0` (D-313).
- `p6_0bs_mtk_claims.jl`: the field `c` of `P60bsAll`. Also the D-159 wording rule amended under the B-only ruling (user ruling 2026-11-10): the forbidden pattern "fields are written as `PDESystem`" is removed, because under D-317 it is true; its sentence moves to the true sentences of the negative controls. Every rule that forbids claiming that MTK compiles, solves or steps the fields stays. A new negative control, "The fields are written as `PDESystem`s; the fields are stepped by ModelingToolkit.", must match that rule. This is one of three assertion changes in this entry (with p6_0e2 and p6_3b below).
- `p6_0c_solver_placement.jl`: `P60cMixed`, `P60cField` and the field of the bad-`@sweep` source.
- `p6_0e2_prime_errors.jl`: the "equation" case becomes "field input binding": `m′` written in a `@fields` binding is refused with the same message. This changes what is asserted: the refused statement is now a `@fields` binding, not an equation. The base model's `u(field)` declaration has no field line and stays.
- `p6_0g_kind_classes.jl`: the field `q` of `P60gC`, `P60gX`, `P60gCTip` and `P60gXSpare`; its input is bound to `ismember(kind, endothelial)` or to the explicit kinds.
- `p6_0o_abstract_system.jl`: `P60oField`.
- `p6_0y_stable_substeps.jl`: `P60yField` (three reactions).
- `p6_3b_boundary_schedule.jl`: every field model (ring, sink, faces 2D and 3D, order, lifecycle, Merks-shaped, host). The three error cases that named the offender of a bad `@boundary` now name it in B. A face condition on the periodic axis is refused ("periodic"). A field on (t, x, y, z) with a condition on its `z` face, coupled to the 2D lattice, is refused by the lattice-axis check. This assertion gains a condition: the message must name `z` and also contain "the lattice of `p63b` has 2 axes" (wave-2 review S2). The `wb` case now checks a condition that sets no field: a masked condition on an input that reads the site variable `wb` is refused, naming `wb`. This tests a different path from A's check, "`@boundary` on a non-field variable", which B has no spelling for. The name check is tightened from `occursin("wb", msg)` to `occursin(r"\bwb\b", msg)` (wave-2 review fixup): the input is now called `wbin`, and the old substring check would also pass on a message that names only `wbin`. The header maps each `@boundary` entry to its condition. The check `:Dirichlet in keys(Potts.DSL)` still holds and stays until F4-B6 removes that vocabulary.
- `p6_3d_merks_split.jl`: comments only (the border clamp is now the masked condition of the Merks `PDESystem`, F4-B4m).
- `p6_5c_predicate_source.jl`: every field fixture. The predicate is bound to an input `src`. `src` is a real input, not `::Bool`, because the coupling does not take the neighbor fold `any(… for n in …)` as a truth value.

`p6_0bo_initialization.jl` declares `cfield(field)` only to show that an initialization equation on a field is refused. It has no field line, so it is not changed.

## D-320 (formerly D-F4-B6) Front end A's field surface is deleted (2026-11-10; user rulings 2026-11-10; standing frozen-edit OK 2026-11-05; D-317)

F4-B6 removes front end A's field surface with no deprecations, aliases or stubs. Removed: the `@boundary` and `@bcs` sections, the field lines of `@equations`, `Dirichlet`, `NoFlux`, `Flux`, `Robin`, `BoundaryEntry` and their helpers, and `PottsPart.boundaries` with its plumbing. The model-body names `Δ`, `Advect`, `DivKGrad`, `Upwind1`, `masked`, `Differential` and `Shift` are removed; they live in `Potts.Fields`. A static `c(field)` declaration with no field line stays (units, algebraic and initialization checks, a drive reading a field set by the operating point).

User rulings of 2026-11-10 (after the B6 inventory, research/field-compiler/f4/F4-B6-inventory.md):

- B6 is approved as inventoried. `PottsEntity` and `_no_membership_sugar` stay, shared with B (this amends F4 design §11).
- The precompile workload is ported to B in the B6 commit (`_precompile_fields`, coupled by `@fields` and by `Potts.couple`).
- The removed body names error inside `@potts_model` and point to `@fields`.
- `PottsSystem(; equations = [D(c) ~ ...])` with a `:field` variable is refused, pointing to `Potts.couple`.
- The frozen edits below go under the standing frozen-edit OK. Any fingerprint re-pin still needs the user's OK; B6 re-pins none.

New refusals (ordinary `ArgumentError`s, each tested in test/fields_couple.jl with a negative control at 866ea0e9):

- a field line in `@equations`: names the field and points to `using Potts.Fields` and `@fields c = pdesys (input => expression)`;
- a removed body name read in a model body that does not define it: points to `using Potts.Fields` and `@fields`;
- a field equation in `PottsSystem(; equations)` that no coupled `PDESystem` brought: points to `Potts.couple(model, pdesys; inputs)`.

Frozen edits (only what the removal forces; no tolerance, pin or run length changes):

- `lib/PottsModels/test/guardrails.jl` `DSL_NAMES`: `:Dirichlet`, `:NoFlux`, `:Δ`, `:Flux` and `:Robin` are removed from the reviewed DSL surface, with a comment citing this entry. guardrails.jl is not listed in frozen.toml.
- `lib/PottsModels/test/acceptance/p6_3b_boundary_schedule.jl:752`: `@test :Dirichlet in keys(Potts.DSL) && :NoFlux in keys(Potts.DSL)` becomes `@test !(:Dirichlet in keys(Potts.DSL)) && !(:NoFlux in keys(Potts.DSL))`. D-319 kept the check "until F4-B6 removes that vocabulary"; the assertion now checks the removal. New sha256 in frozen.toml.
- `lib/PottsModels/reproductions/01_merks.jl` (frozen under D-254): comments only. The condensed model listing and two rows of the deviation table showed front end A's field lines and `@boundary`; they now show the `MerksField` PDESystem coupled with `@fields`, as the model in PottsModels is written (F4-B4m). No code line, value or assertion changes. New sha256 in frozen.toml.

Tests: the A-only tests are deleted. Where a B test was checked only against its A twin, it gets an independent oracle: LatticePDE's own run of the same `PDESystem` (with hand-computed inputs per MCS window for moving cells), a hand FTCS or ghost-rule value, a hand value of a Robin slot, or a scalar spelling of an array field.

Soft record change (test/fields_identity_records.jl, soft set): FdVolumeRead read the bare word `volume` in A and was refused at build (route `refused`). In B it binds the cell quantity at the owner (`volume => volume[owner]`) and builds: its route becomes `auto`, with the fingerprint `0x6bb59d436f7176c5` and its program entries recorded at the F4-B6a fixup. No other record moved. Approved by the user on 2026-11-11 (as relayed to the B6 review builder by the coordinator).

Review fixes (F4-B6 review, 2026-11-11; tests in test/fields_couple_b6.jl, negative controls at 071a1cc7 in ~/lpwork/f4B6r/nc.log):

- `@bcs` and `@boundary` in a model body are refused with an `ArgumentError` that names the route: the conditions are the second argument of the field's `PDESystem`, coupled with `@fields` (before, ``UndefVarError: `@bcs` not defined``). No shim or alias.
- `Potts.field_inputs(integ)` gives the inputs of `Potts.fields(model)`, by the names `Potts.fields` gives them, so `discretize(Potts.fields(model), disc; inputs = collect(Potts.field_inputs(integ)))` builds and matches the coupled run with σ frozen, for a `Coarse(2)` field too. The names: `kind`, `domain`, the coupled PDESystem's input name for a binding to exactly one CPM read (`vol => volume[owner]` gives `vol`), else the read as the model writes it (`volume[owner]`). Only the exported `PDESystem` is renamed: the field compiler's own system, its input routing and every fingerprint keep the generated names. A binding to a kind expression (`endo => kind == A`) is written into the equations, so its input is `kind`: `field_inputs` no longer gives `endo`, and `discretize` of the user's own `PDESystem` with `field_inputs` no longer applies to kind bindings (that route folded a Bool input by its mean on a coarse grid, while the model reads the block's owner).
- A spatial operator of a bound input (`Δ(endo)` with `endo => kind == A`) is refused in the model's words (`applies Δ to kind == A, a CPM value`), with the route: a site variable set by `@after_mcs` and read by the PDESystem as an unbound input. That route now works on a lattice with a closed axis: a site variable (or a field with no equation) that an operator reads has no flux through a closed face (before, LatticeFields refused it: "field `v` has no boundary rule"). On a lattice periodic on every axis nothing changes. No fingerprint moves: every model this changes was refused before.
- A field operator in a model line (`Δ(c)[target]` under `using Potts.Fields`) is refused with the route of an aux field `L(t, x, y) ~ Δ(c(t, x, y))` read as `L[target]` (before, "cannot index").
- Front end A's wording is gone from the refusals: the Robin coefficient names `t` and the read as the PDESystem writes it (`u(t, x, y)`, `u(t, 0, y)`, not `t`); a field equation is `Differential(t)(c(t, x, y)) ~ …`; a field declaration is `@variables c(..) = 0.5 [bounds = (0, 1)]` in a PDESystem; a condition with no recorded PDESystem is a condition of the fields' PDESystem, not `@bcs`. The model's-own-`x` branch of the axis check is removed (a PDESystem's `x` is its own variable, so the branch was unreachable).

## D-321 (formerly D-F4-16) F4-16 (the full Galerkin coarse hierarchy) is dropped; rule M stays (2026-11-07; user ruling; F4 design §9.1, research/field-compiler/f4/F4-16-galerkin.md §11)

- **Why.** The testbed (`F4-16-galerkin.md` §11): cell-centered bilinear RAP gives 21/25-point coarse operators in 2D and 81/125-point in 3D. Full Galerkin with PCG takes fewer iterations (4–7 against 6–10) but more work than rule M with PCG: even on 2D Jiang, +31–74% in 3D, on Bauer and on the field row. Both truncations lose (diagonal lumping diverges).
- **Decision.** The rule-M hierarchy stays for every implicit group. Per-site Robin faces use the existing coarse `sbox` fold (F4-12b). The hexagonal lattice keeps rule M; a two-ring hexagonal Galerkin RAP is a later item.

## D-322 (formerly D-INT-1) Integration of the field-compiler line onto monorepo: frozen resolutions and removed pins (2026-11-11; user rulings 2026-11-11: "integrate now as ONE local branch", then "fuck the repin, move straight to TS (the test-suite phase); I accept any and all git wizardry needed"; standing frozen-edit OK 2026-11-05)

Amended by D-343 (2026-11-27): the CPU checkerboard is reproducible at any thread count, except for models whose copy step reads a cluster total or adds non-integer values to one, or reads another cell's state through an index. Other models no longer need `threads = false` for a reproducible run. The excepted models still need it until the read layer claims those cells (D-354); since `threads` was removed (user ruling 2026-11-27), they are reproducible only on one Julia thread. Amended 2026-11-28 (D-343, W0.6): cluster roots are claimed now, so a copy step's reads of cluster totals are exact on the CPU; only a copy step that reads another cell's state through an index can still race at more than one thread. Amended by D-359 (2026-11-28): no cross-thread-count tests; determinism promised only for the same machine, thread count and device. Amended by D-370 (2026-11-30): a CPU checkerboard run repeats from its seed only on one Julia thread.

- **What.** Branch `lp/int2` holds the C series, F1, F2, F3 and F4 (from `lp/f4-w3` 70f5ce1b, fixups folded, one commit per item) on `origin/monorepo` 9fdd6231, which brought the lockless block checkerboard (D-271), the CI dependency lock (D-272) and device ensembles (D-273).
- **Pins that changed on one side.** A frozen pin that only monorepo re-pinned (D-271) takes monorepo's value; a pin that only this line re-pinned (D-270, D-C9, D-319) takes this line's value.
- **Pins that changed on both sides are removed.** Each was re-pinned once for the field compiler (D-303, D-307, D-308, D-309) and once for the lockless checkerboard (D-271), so the combined value is new. By the user's ruling they are not re-pinned: each assertion is removed, with the comment `# pin removed at integration (D-322); replaced by a correctness test in the TS series`, and its loop skips the model (`haskey(…) || continue`). The TS series replaces them with correctness tests.
  - `p6_0aq_acceptance_fingerprint.jl` (lines 254, 262): "MerksVasculogenesis".
  - `p6_0p_cadence_fingerprint.jl` (lines 337, 349): "MerksVasculogenesis".
  - `p6_0ax_gather_scan.jl` (lines 564, 572): "MerksVasculogenesis".
  - `p6_0au_integral_readers.jl` (lines 356, 368): :MerksVasculogenesis.
  - `p6_0c2_canonical_followups.jl` (lines 541, 549): "MerksVasculogenesis".
  - `p6_0av_mcs_duration.jl` (lines 353, 362): "MerksVasculogenesis".
  - `p6_0ag_ode_expand_all.jl` (lines 344, 407): :MerksVasculogenesis.
  - `p6_0x_gather_ode_alloc.jl` (lines 192, 251): :MerksVasculogenesis.
  - `p6_0ah_canonical_term_order.jl` (lines 377, 384): :MerksVasculogenesis.
  - `p6_0as_sweep_validation.jl` (lines 354, 362): "MerksVasculogenesis".
  - `p6_0at_relation_fingerprint.jl` (lines 463, 486): "MerksVasculogenesis".
  - `p6_0t_integral_refresh.jl` (lines 469, 478): :MerksVasculogenesis.
  - `p6_0g_kind_classes.jl` (lines 634, 658, 974, 982): P60G_X_PIN, "MerksVasculogenesis".
  - `p6_0o_abstract_system.jl` (lines 622, 635, 651): "MerksVasculogenesis Float32", "MerksVasculogenesis Float64", "MerksVasculogenesis contact-inhibited Float32", "MerksVasculogenesis contact-inhibited Float64", "fixture field Float64".
  - `p6_0bk2_skip_interior.jl` (lines 239, 281): "GG 72²", "cubes 16³".
  - `p6_0v3_launch_fusion.jl` (lines 230, 352): Float64, Float32.
- **The F2 guard (test/fields_identity.jl, not frozen).** Its copies of the removed pins (`GD_PINS`) are removed, and the 20 fingerprint records that moved with monorepo's codegen (pair-only hoisting, D-271) are no longer compared (`GD_UNPINNED`: the Merks models, Merks2006, Merks2008, the fixture field, P60gX and the four GiMerks implicit fixtures). No behavior record (`|n`, `|digest|`) moved; all are still compared.
- **Other frozen resolutions.** None changes what a frozen test asserts beyond the removals above: assertion and comment lines are combined line by line from both sides, and `frozen.toml` names this entry for the sixteen files above, with their recomputed hashes.
- **Code resolutions.** The checkerboard is monorepo's lockless one. The sub-MCS `Repeat` pass (C8) splits the MCS's `P` block phases (`n` must divide `P`, 64 by default) where it split the color passes; the moments re-center after each pass. The claim functions this line extended (F3-23: a cluster claim for a weighted `cluster_surface`) are gone with the claims (D-271). Monorepo's pair-only hoisting (`_hoist_pair_terms`) treats a tagged quantity as a leaf, as it treats a plain symbol: since C3, `site(t)` and the site variables are calls, and without this the bare `sn`/`target` indices were bound as pair terms (the P6.0e mutant test found it). The C2 host-executor test runs the checkerboard with `threads = false` (a threaded lockless phase is not reproducible) and keeps its threaded site phase; the PG-13 static allocation check of the old color kernels is dropped. Monorepo also dropped the CorePotts `Exec` / arbitrary threaded-vs-serial checkerboard invariance: the CPU checkerboard launches KernelAbstractions directly rather than through `Exec`, deterministic serial runs pin `threads = false`, and 4-thread checkerboard Split/Global-veto invariants live in `[Multithreaded]` under `julia -t 4`.
- **Commits.** Eleven review fixups that change code of later items stay as their own `… follow-up:` commits after those items.

## D-323 (formerly D-F4-15) A coarse field folds every fine read by the block mean; the plurality owner is removed (2026-11-11, F4-15; user ruling 2026-11-11: "u can repin in the name of accuracy"; amends F3-16 review r1 S1)

- **Why.** On a `Coarse(k)` grid a coupled binding (`sec => kind == A`) was inlined into the equation and read at the block's plurality owner, while the same PDESystem run standalone folded its `Bool` input `sec` by the block mean. On a block a cell covers in part the two differed (0.25 at Coarse(2) in the F4-B6 round trip), and the owner rule does not conserve the total source.
- **Decision.** One rule in LatticePDE's lowering for every fine read, real, `Bool` or integer (`kind`): the largest part of a term that reads a fine field and is not linear in it is replaced by its block mean, with the fine reads at each child. A condition used as a number (a sum, a product, an operator coefficient, the right side) is a 0/1 value and folds by its mean: `kind == P`, `ismember(kind, g)` and `at(R, kind)` are the means of their fine values. Only a condition used as a condition (a mask's predicate, the domain) folds by Majority. Because the rule is in the lowering, a bound input and its binding written in the equation fold alike, on the coupled path and on the standalone path (no privileged path), and the total source over the lattice is the fine total. A mean of a kind indicator or a kind table lies in the range of its fine values, so the stability bound stays valid.
- **Removed.** The `owner:<input>:<level>` kernels, `_owner_load`, the `:sum` and `:owner` fold kinds. The IR's RESTRICT `:plurality` stays (LatticeFields), unused by LatticePDE.
- **Remaining loss** (fixup, F4-15 review should-fix 1). A mask (`masked(kind == medium, v)`) still folds by Majority, so a node whose block is more than half masked is held at `v` and the sources of its free sites are overwritten. On the Jiang-like model (test/fields_jiang_model.jl, σ frozen) that is 709 of the 4509 P and Q sites (15.7%) for the O₂, glucose and lactate rates, and 1 of the 1593 units of the inhibitor's source `Q + 2N` (~/lpwork/rf15/A3.log). So "the total source over the lattice is the fine total" holds for a field with no mask only. Superseded by D-324 (the loss is 0).
- **Pins.** No frozen pin moved. Replaced by properties, not re-pinned:
  - test/fields_identity.jl (F2 guard, soft set): 14 records of `GjJiangLike BackwardEuler|Float64` (the digests of `cell.ocell` and of `o`, `g`, `l`, `gf`, `inh` and their `__next`, the fingerprint, `g1|fingerprint_text`, `g1|arrays`; old values in test/fields_identity_records.jl) are no longer compared (`GD_F415`); test/fields_jiang.jl checks that the model equals its PDESystem with `Potts.field_inputs(integ, pdesys)` to 1e-14.
  - test/fields_couple_b6.jl: `b6_pde_round_trip(B6Coarse, …)[1] > 0.1` (the measured gap) becomes `≤ 1e-14` on three layouts that cover blocks in part, plus a conservation test.
  - test/fields_couple.jl (CrCrs): the hand oracle `cr_owner_endo` is replaced by the per-site `kind == A`, on the moving CPM layout.
  - lib/LatticePDE/test/coarse.jl: the owner tests (`cowner`, the S1 ties) become block-mean and conservation tests; the hand-coarsened twins read kind expressions as real inputs of their block means and agree to rounding (rtol 1e-13 explicit, 1e-10 implicit) instead of bitwise.

## D-274 Every pin outside `lib/PottsModels` is deleted, not replaced (2026-11-12; user ruling "get rid of all pinning", choice "delete the pins now, no replacement"; TS-R2 §4, rows R1, R3, R4, R5, R6, R8)

- **What.** The LatticeFields test tree, the LatticePDE test tree and the Potts root test tree carry no assertion whose only content is that a literal recorded from an earlier commit still matches. Deleted, not replaced: no pin is re-pinned, no tolerance is widened, no version gate is added, and no `src/` line changes. PottsModels, CorePotts and MakiePotts keep their pins; `lib/PottsModels/frozen.toml` is untouched.
- **The F2 guard (R4).** `test/fields_identity.jl` (794 lines), `test/fields_identity_fill.jl` (59) and `test/fields_identity_records.jl` (969) are deleted with the runner entry in `test/potts.jl`. With them go `GD_RECORDS` (921 records: 70 problem fingerprints, 432 code-shape records, 159 state digests, 70 canonical solver strings, 77 substep counts, 70 group counts, 43 route strings), `GD_FILL` (55 recorded fill-order strings), `GD_M20_CPU` (6) and `GD_M20_ROCM` (3) bitwise-parent strings, and the emptied plumbing they hang on (`GD_PINS`, `GD_F415`, `GD_UNPINNED`, `gd_compare`, `gd_pinned`, `gd_label`, the two record testsets). The guard's copies of fixtures (`P60oField`, `P60gX`, the `GdAudit*` models, `GdP65cbAny`, `GdB`, `GD_IMPLICIT`, `gd_jiang!`) go with it; the audit models exist in `test/audit.jl`.
- **What the guard's deletion does not take (its behavioral content).** The three 500² warm-MCS allocation gates (F2-08a/b/c, `@allocated == 0`) move to `test/fields_pipeline.jl` unchanged, and the ROCm hard-set gate keeps its device-against-CPU equality (`σ` equal, site arrays within a relative 1e-5 at Float32) over the models that exist in the tree (`MerksVasculogenesis`, `Merks2006`, `FdTwo`, `FdMask`). Its F2-07 update-pass equality is deleted because it is a code-shape comparison; the gate itself stays in `lib/LatticePDE/src/problems.jl` (`_check_fusion`, on with `LATTICEPDE_CHECK_FUSION=1`, which the suites set) and in `lib/LatticePDE/test/groups.jl`.
- **Fingerprint literals (R3, R5).** `test/symbolic.jl` (P6.0t: `prob.f.fingerprint == 0x38850600cfaa35ae`) is deleted, and the `PottsProblem` construction that existed only to read it. Every other fingerprint assertion in the three trees compares two problems built inside the test.
- **Recorded numeric results (R1).** `FAM_PINS` in `lib/LatticePDE/test/families.jl:40-63` asserted `(repr(sum(u)), repr(u[1]), repr(u[end]))` for seven cases, recorded at `3ed05c3b`, and it is deleted with its assertion and `fam_digest`. What it had become: on Julia 1.13.3 at `9adc2be7` with the F4-15b source, `BackwardEuler` and `QuasiSteady` differ from their recorded triples in the `sum` component's last digit only (`39.58397959572821` against `...216`, `83.97825902430269` against `...273`, 1.8e-16 and 5.1e-16 relative), while `repr(u[1])` and `repr(u[end])` are bitwise identical to the pins, and `CrankNicolson` and `BDF2`, which use the same inner solver, matched exactly. Attribution to the Julia version is unknown and unmeasured: a probe of `families.jl` alone cannot be run, and settling it would need the whole group under both versions, which the disposition does not depend on. The reason it does not: a 64-element reduction inside a PCG solve at `rtol = 1e-12` that differs in its last digit while both endpoints are bitwise identical has not moved its solution, so the digest is measuring summation order, not correctness. It fails for a reason no user-visible behavior distinguishes. Ordinary oracles and properties replace it.
- **The three cases whose only value assertion this was.** `QuasiSteady`, `FieldGroups` and `ExplicitMap` had no other value check in `families.jl` once `FAM_PINS` went. Each gets an oracle inside the file, and the drift measurement above says exactly how far the recorded values had moved: `ExplicitEuler`, `CrankNicolson`, `BDF2`, `FieldGroups` and `ExplicitMap` matched bitwise, `BackwardEuler` and `QuasiSteady` differed in the `sum` component only (1.8e-16 and 5.1e-16 relative).
  - `FieldGroups`: the group cut does not touch a field it does not feed. `u` reads nothing but the coordinates, so its trajectory inside the grouped solve of `fam_chain` is compared with the same field solved alone, at every save, bitwise.
  - `ExplicitMap`: the map is `(N(x + h) + N(x - h)) / 2` and `fam_map` gives no boundary rule, so a read beyond a face takes 0 (measured: the first and last cell of a column average with 0, the interior cells average their two neighbours). The hand stencil is compared with one map step of the problem and with the whole span of three steps, exactly, because every value it produces is dyadic.
  - `QuasiSteady`: the case is `BackwardEuler` on the two-field steady system `fam_steady`. Eliminating `v` gives `Δu (Dc + 0.1 k) - 0.1 Dc Δ²u + (1 - k) u = 0`; with `k = 1` and `Dc = 0.2` that is `Δu = 0`, so `u = v` is constant and the face `u(t, 0, y) = 1.0` fixes `u = v = 1`. The transient has no closed form, so the case is checked where it has one: the same run continued to t = 2000 sits on that state. The bound is derived, not chosen: a mode with `Δ` eigenvalue `-μ` decays at `-0.3μ` for small `μ`, the smallest nonzero `μ` of an 8² lattice is at least 0.03, so every mode is damped by at least e^-18 over t = 2000; the initial profile lies in [0, 1], so the mode amplitudes are at most 1; and the inner solve runs at rtol 1e-12. The 1e-6 asserted is one order above the derived e^-18 = 1.5e-8 and six above the inner solve's accuracy. This is the one case where the deleted triple was the transient's only record; the steady state is what the algorithm promises, and it is now checked against mathematics instead of against a number.
- **Print and cache-key properties added in review (R8).** A default stays out of the display: `!occursin("budget", repr(DevicePCG()))`, `!occursin("cycles", repr(Multigrid()))`, `!occursin("budget", repr(DeviceGMRES()))`. The canonical text is a cache key and not a display form, in one loop over `ExplicitEuler`, `ExplicitMap`, `BackwardEuler`, `CrankNicolson`, `BDF2`, `QuasiSteady`, `DevicePCG`, `Multigrid` and `DeviceGMRES`, plus `V`: two separately built equal algorithms share it, a difference in any field shows in it, and it differs from the display wherever a default exists to leave out.
- **Layout values (R6).** `test/layouts.jl`: the recorded `Scattered` corners for seed 7 (`[(2, 27), (6, 8), (13, 6)]`) are deleted; the same-seed and different-seed comparisons stay.
- **Recorded strings (R8).** Canonical solver texts (the fingerprint seed) are deleted in `test/solvers.jl` (5), `test/fields.jl` (6), `test/fields_steppers.jl` (1), `lib/LatticePDE/test/numbers.jl` (2), `quasisteady.jl` (4), `coupled.jl` (1), `cranknicolson.jl` (1); `repr` texts in `lib/LatticeFields/test/solvers/faces.jl` (4), `coupled.jl` (2), `cranknicolson.jl` (1), `bdf2.jl` (1), `quasisteady.jl` (2), `implicit.jl` (2, `sprint(show, …)`), and `string(tb) == "Dk"` in `groups.jl`. What the properties keep, computed inside the test: the display round-trips (`eval(Meta.parse(repr(s))) == s` over every public solver, multigrid and cycle object), the two front ends print one canonical text byte for byte, a canonical text has no `dt`, and `init` and `compute_T` appear in it only when set. The list of removed assertions with nothing in their place, stated so coverage is not inferred from a green gate: the canonical text of `ExplicitMap()`, of `DevicePCG()`, of `Multigrid()`, of `:auto` and of `DevicePCG(; precond = Multigrid(V(3, 3)), budget = 12)`, the no-argument text of `DeviceGMRES()`, `BDF2()`, `CrankNicolson()` and `QuasiSteady()`, the canonical text of `CrankNicolson()` and `QuasiSteady()` themselves, the one-line `_canonical` texts in `test/solvers.jl` for `ExplicitMap`, `ExplicitEuler(; substeps = 2)` and `_ode_solver(ExplicitEuler(; lower = -1.0))`, and the `Scattered` corners of seed 7 in `test/layouts.jl`. Each of those objects still round-trips through `repr` and still enters a fingerprint where it is part of a model; none is asserted by text anywhere after this entry.
- **Not pins, kept.** Hand-derived known answers (substep counts from the bound formula, the `REFERENCE` multigrid iteration table from the Float64 reference implementation, the port values in `discretize.jl`), refusals and their wording, `field_report` lines and other human-facing output formats, API-surface checks, tolerance bounds, the in-test digests of `test/cell_sums.jl` (1, 4 and 8 threads compared against each other), and every comparison against an oracle, an invariant or a brute-force value.
- **Cost.** The guard was 232 s of the Potts group (M, TS-R2 §0); the group's wall time with and without it is reported with the TS2 gate logs.
- **Left for a later commit (not this one, which is tests only).** `src/fields.jl:678-682` still points its comment at `test/fields_identity.jl` and defines `_EulerUpdate`, whose only caller was the deleted F2-07 gate.

## D-275 The model pins and the frozen mechanism are removed (TS2, the plan row; 2026-11-12; user ruling 2026-11-12: "get rid of all pinning", option chosen: "delete the pins now, no replacement"; branch `lp/pins-pm` at 9adc2be7)

- **Why.** A pin asserts that a recorded literal still matches: it fires on change, not on error, and it carries no correctness information (TS-R2 §0 finding 2). By the ruling nothing replaces them: no property file, no tolerance change, no re-pinned literal, no version gate.
- **What.** Every pin in `lib/PottsModels/test` is deleted, and so is the `frozen.toml` mechanism that maintained them. 112 paths under `lib/PottsModels/test` change (91 acceptance, 17 reproduction test files, `runtests.jl`, `shard_weights.toml`, and `frozen.toml` with `frozen.jl` deleted), plus `.github/workflows/ci.yml`, `tools/pc/item.sh`, the five reproduction page builders, and `tools/frozen_diff.jl` with `tools/test/frozen_diff.jl` (deleted); the whole change is 546 insertions against 3013 deletions in 122 files, 455 lines removed from the test tree carrying a 32-hex or longer literal or a 64-bit hex constant, and 130 removed `@test` lines. Classes removed (TS-R2 items R1, R3, R5, R8, and the D-250 retirement in R9):
  - **Problem fingerprints** (`P60AF_FP_*`, `P60AG_PUBLISHED`, `P60AH_FINGERPRINTS`, `P60AQ_FINGERPRINTS`, `P60AR_FINGERPRINTS`/`_OLD_`, `P60AS_FINGERPRINTS`, `P60AT_FINGERPRINTS`/`_OLD_`, `P60AU_FINGERPRINTS`, `P60AV_FINGERPRINTS`, `P60AW_FINGERPRINTS`, `P60AX_FINGERPRINTS`, `p60b2_FP_*`, `P60C2_FINGERPRINTS`, `P60G_PUBLISHED`, `P60O_PINS`, `P60P_FINGERPRINTS`, `P60T_FINGERPRINTS`, `P60U_FINGERPRINTS`, `p60x_FINGERPRINTS`/`_PUBLISHED`, `P63A_TRACK_FINGERPRINT`, `P63J_PLAIN_FINGERPRINTS`, `P64A1_REF_FINGERPRINT`, `P65B_PLAIN_FP`, `P65CB_NOFIELD_FP`, `p60c_MERKS_OLD_FINGERPRINT`, and the inline literal in `p6_0as`, `p6_0g`, `p6_0ca`, `p6_15c`).
  - **Code shapes**: `P60BK2_IR`/`P60BK2_IR_VERSION` and `p60bk2_ir_hash` (R3/U3's hot-loop IR sha), and the raw/canonical generated-code sha256 records in `P60O_PINS`.
  - **State and trajectory digests**: `P60BK2_SKIP`/`_SEQ`/`_CB` (30 records), `P60V3_MERKS_DIGESTS`, `P64B1_SEQ_GG`/`_SEQ_OPENVT`, `P64A1_REF_SHA`, the `pins` array of `p6_0ba`, the `(fp, digest)` pairs of `p6_0ca`.
  - **Layout digests**: `P61A5_PINS`/`P61A5_GG_PINS`/`P61A5_AKEEB_PINS` (110), `P61A6_AKEEB` (16 rows), `P61A7_EXPECTED` (97), `P61A7_MERKS`, `P61A7_TIMED`, `P61A7_LIMIT`, `P61E_DIGESTS`, `P65C_REGRESSION`.
  - **Recorded numeric results**: `P60AG_RESULTS` (96 entries), `P60BN_RECORDED`, `P60BN_MERKS_σ`/`_CSUM`, `p60x_RESULTS` (40 entries), `p60y_EXPLICIT`'s bit patterns, `p60y_MERKS_BITS`.
  - **Recorded counts**: `P60V3_LAUNCHES` (the per-model launch windows), the `painted` counts of the layout tables, the `accepted`/`attempts`/`divisions` fields of the trajectory records, the `n` of `P60O_PINS`.
  - **The frozen mechanism**: `lib/PottsModels/test/frozen.toml` (123 `path =` entries with a sha256 each), `lib/PottsModels/test/frozen.jl`, its entry in `runtests.jl`, the CI steps "Frozen acceptance tests are unchanged" and "Re-freeze classifier (tools/frozen_diff.jl, D-250)" with the `fetch-depth: 0` they needed, `tools/frozen_diff.jl` (227 lines) and its test `tools/test/frozen_diff.jl`, and the two assertions that compared a record's `frozen_test_sha256` to the hash of the test file itself (`reproductions/01_merks_page.jl` testset (a) and `reproductions/01_merks_01b.jl` "01b FULL record"); the recorded hash stays as data. D-250's re-pin path has no input left, so it is retired here. The stale `Frozen (AUTONOMY §7.3)` markers are removed from the file headers.
- **Dangling references outside the test tree.** `tools/pc/item.sh` ran `frozen.jl` as a step of every lane run; the step and the "frozen check" phrase in its header are gone, so the tool no longer executes a deleted file. The three page builders that print a status line under their tables (`reproductions/01_merks.jl`, `09_cell_sorting.jl`, `10_akeeb.jl`) read `test/frozen.toml` to choose between "It is frozen" and "It is not frozen yet: the pre-registration commit is pending"; with the file deleted the guard made all three pages assert the second, which is false. The lookup and the conditional are removed and the sentence keeps its true part only (the last commit that changed the page, plus the uncommitted-edits clause). No replacement status line is invented. The stale "the frozen test" wording in the five page builders that carry it is changed to "the test", and the two places that printed the record's `frozen_test_sha256` call it the record's stamp of the test file, which is still true.
- **Not removed (not model pins).** Provenance sha256 of committed FULL data (`P615K_PINNED`, the `frozen_test_sha256` recorded *as data* in a record's `provenance.toml`), known-answer tests of a published algorithm (SplitMix64 in `p6_0w`), RNG constants and seeds, and external reference values (the consortium TST and C++ values, the 2024 OpenVT parameter set).
- **Behavioral assertions kept, and how.** No oracle, invariant, conservation law, brute-force comparison or refusal is deleted. Three groups needed a rewrite so the assertion no longer read a literal, and each now compares two values computed in the test:
  - `p6_0ag` "the fixtures": the ODE values after 10 MCS are computed live instead of read from `P60AG_RESULTS` (the values must be finite, differ from the initial ones, and separate the two algorithms).
  - default identities: `p6_0as` (`Metropolis(offset = 0)` and `offset = -0.0` against `Metropolis()`), `p6_0at` (an unread or observed-only relation against the base model's fingerprint), `p6_0ar` (the default neighbourhood against `VonNeumann(1)`), `p6_0b2` (a re-declared inherited edge variable against its explicit twin). Each compares two values computed in the test.
  - `p6_0bk2`, `p6_3a`, `p6_1a6`, `p6_4b1`, `p6_4a1`, `p6_0ca`, `p6_1a5`: determinism and option-identity comparisons (a run against itself, `skip_interior = false` against the default, `track = ()` against the default, a layout against the closed-lattice twin, one digest computed twice).
  - `p6_1a7`: the 26-case table of placement digests is replaced by an independent oracle. `p61a7_oracle` re-derives the documented rule from its prose (a `StableRNG` stream, one draw per attempt, rejection by the pairwise Chebyshev test, 10,000 draws) and its placed boxes must equal the library's, at three gaps and five seeds; two properties are asserted on top (a periodic axis changes the placement for gap ≥ 1 and never for gap 0; a layered `Scattered`'s painted sites equal the oracle's, with only the last layer's kind present), the single-layer report rows are checked for `requested = painted`, `dropped = misses = 0`, and the acceptance predicate itself (one axis `gap` clear is enough, the wrap arcs of a periodic axis count) is covered by nine hand cases.
- **Follow-up outside this commit's edit set.** The three page builders `lib/PottsModels/reproductions/01_merks.jl` (line 663), `09_cell_sorting.jl` (605) and `10_akeeb.jl` (549) read `test/frozen.toml` to decide a banner ("It is frozen (…)" against "It is not frozen yet: the pre-registration commit is pending…"). With the file gone, `isfile` is false and the pages render the "not frozen yet" branch, which is now wrong. No test asserts that text and the docs build still succeeds; the fix (drop the `page_frozen` clause) is a three-line change outside the paths this item may edit, so it is left for the coordinator.
- **What is lost.** Undetected change of the generated code, the random stream or the floating-point order (the D-102/D-122/D-124/D-247/D-306/D-271 class): no test fails on it now. Cross-version checkpoint compatibility has no test. This is the ruling's accepted cost (performance over exactness).

## D-324 (formerly D-F4-15b) A mask on a coarse grid blends: a node blocked in part holds its free part (2026-11-12, F4-15b; user ruling 2026-11-12: fractional masks before the push, for accuracy; amends D-323)

- **Why.** Under D-323 a mask's predicate folded by Majority: a node whose block was more than half masked was held at `v`, and the sources of its free sites were lost (Jiang-like model: 15.7% of the P and Q sites). A node less than half masked folded its sources over the whole block, masked sites included.
- **Semantics.** Let `f` be the masked fraction of a node's block. The masked sites hold `v`. The node holds `w`, the value of the free part (the `(1 - f) n` free sites). The block mean is `f v + (1 - f) w`. The fine reads in the field's equation and its operator coefficients fold over the free children, `Σ_free r / #free`. So `#free · dw/dt` is the fine sum of the folded fine reads (the equation's sources and coefficients) over the free sites, and no source of a free site is lost. The spatial operator acts on the node values and is not a fine sum: the flux through a face is the operator's, not a sum over the free children. A node is masked when `f = 1` (the mask kernel folds by `:all`); at `f = 0` the fold is the old whole mean.
- **Derivation.** The free part is a scalar ODE `w' = R̃(w)`, `R̃` the free-site mean of the folded reads. ExplicitEuler: `w⁺ = w + h R̃(w)`; the block mean then is `f v + (1 - f) w⁺`, so its change is `h · (#free/n) R̃`, the fine free total of the folded reads (the operator term is not conserved this way). The implicit steppers solve the free part's own row (BackwardEuler `w⁺ - w - h R̃(w⁺) = 0`; CrankNicolson, BDF2 and QuasiSteady likewise). Multiplied by `(1 - f)` this is the row `f(u - v) + (1 - f)(w⁺ - w - h R̃)` with `u = f v + (1 - f) w⁺`. The suggested form with `uⁿ` (the block mean) as the old value, `f(u - v) + (1 - f)(u - uⁿ - h R(u))`, is not consistent: its fixed point `u = v + (1 - f) h R / f` depends on `h` and tends to `v` as `h → 0`. Storing `w`, not the block mean, also keeps `R̃` evaluated at the free value. Evaluated at the block mean, a decay `-k u` takes the masked content too (the block mean decays to 0, not to `f v`).
- **Bounds and matrices.** A spatial operator acts on the node values as before, so its rows, the explicit bound and the implicit operator's symmetry are unchanged. A folded coefficient is a free-site mean of fine values, in the range of those values, so the explicit bound and the M-matrix and diagonal dominance of the implicit operator hold where they held. The operator rows fold over the free children as the residual does, so an exact operator stays exact (newton = 1 for a linear group).
- **Exactness.** Whole blocks (`f` in {0, 1}): with the mask predicate's fold depth equal to the term's, `Σ_free v / #free` sums the same children in the same order as the whole mean, and `#free = n` is a power of two, so the result is the old one bitwise; a predicate read at a finer depth is equal mathematically, not bitwise, and the lowering returns the whole mean when every child at the predicate's depth is free (the all-free branch), so the locally fully free case is bitwise too. `Coarse(1)` and the fine grid have no fold: unchanged.
- **The domain** stays Majority. A fractional domain decides where the field exists and where its zero-flux edge runs; blending it is a cut-cell method (face apertures and volume fractions in the operator), not a blend of two values, so it is not equally principled within this rule.
- **The domain in the fold's support** (user ruling 2026-11-12, after the F4-15b review). A blending field's folds of fine reads, its operator coefficients and face values included, intersect the free support with the in-domain children: the mean is `Σ_{free ∩ in-domain} v / #(free ∩ in-domain)`, because a fold averages over the sites where the equation holds and an out-of-domain site has none. With no in-domain free child the mean is over the in-domain children (the block where the field lives everywhere); a node with no in-domain child is not owned and keeps the whole-block mean. The mask stays a per-site modelling choice, the domain is where the equation is defined, and the support is the children under both. Pre-fix the fold read every free child, out-of-domain ones included: the hand test gives 100.0 against 5.0 at a node with 9 in-domain masked children and 7 free out-of-domain ones (`~/lpwork/f4F15b/cdom-nc.log`, at 721d1efb); the fixed tree gives 5.0 and 2.0 (`~/lpwork/f4F15b/cdom.log`).
- **Limits.** (1) No exchange between a block's masked and free parts inside the block (a sub-block interface); the free part exchanges with its neighbors' node values, and a masked neighbor gives `v`. (2) When the mask moves, the free part keeps `w`: newly masked sites take `v` (exact), released sites take `w` (on the fine grid they keep `v`). (3) A CPM read of the field at any site of a blended block reads `w`, at a masked site too. (4) An aux field `K ~ …` on the coarse grid has no mask; a mask condition on an aux field is refused at `discretize`, with the route (mask a rate field), and a source written through an aux field folds over the whole block.
- **Complementary masks** (F4-15 review should-fix 3). `masked(q == 0, v)` and `masked(q != 0, w)` on a block half covered by each: neither node is masked (under D-323 neither was either, by Majority), and each field holds its own free part.
- **Operator coefficients** (review should-fix 4). A fine coefficient is the arithmetic mean of its fine values (over the free children for a blending field), not a homogenized coefficient; documented in docs/src/manual/variables.md and the `Coarse` docstring.
- **Containment (F4-15b review, coordinator ruling 2026-11-12, replaces the withdrawn requirement).** The requirement "the differing values sit inside the 86 partially covered blocks" was wrong: the operator acts on the coarse node values, so a fully free node one stencil step from a node the majority rule held moves, because its Laplacian reads that node's value (`v` under the majority rule, the free part `w` here). The exact closure is the 86 partial blocks plus the free nodes within one in-box stencil step of a majority-held node (Jiang-like model: 12 of the 35 fully free blocks; 0 of the 391 fully masked). The test (`test/fields_jiang.jl`, "F4-15b: the fold differs on partial blocks; one step moves the one-hop closure") builds the majority twin, the same model with the mask at the coarse node so every fold is the whole-block mean, takes one explicit step from a shared state, and asserts the differing set equals the closure exactly, enumerating the 12 with their majority-held neighbours. The row-level statement, the fold is the whole-block mean bitwise at `f = 0` and at `f = 1`, is the existing `f = 0`/`f = 1` test in `lib/LatticePDE/test/coarse.jl`; no tolerance is involved.
- **F3-18 policy (F4-15b review, coordinator ruling 2026-11-12).** The assertion that the two-Newton-step solve equals the 12-step reference to `1e-10` was stricter than the documented policy (`newton = nothing` is a flip pass) and moved with the toolchain (6.4e-8 under 1.13.3, ~1e-15 on 1.12.6). It is replaced by: `Success`, no warning, `newton_budget = 0`, and `max|2-step - 12-step| <= 1e-5 * max(1, |b|)` (user ruling 2026-11-13: the reviewer's tightened bound). That bound is a deliberate policy scale for the remaining convergence error (the measured values are 6.4e-8 under 1.13.3 and ~1e-15 on 1.12.6), not derived from the acceptance: the acceptance (`implicit.jl`) is `dk <= NEWTON_EPS * ||u_k - u^n|| + 10 eps(T) ||u_k||`, relative to the step increment, while the distance from the two-step iterate to the 12-step reference is the remaining convergence error. The 12-step comparison is the real check; the policy scale keeps it visible without pinning the toolchain. This changes a test in a file F4-15b legitimately moves.
- **Pins.** No frozen pin moved (see the gate). The F2 guard re-records five JiangLike mask digests (`GjJiangLike BackwardEuler|Float64|digest|site.{o,g,l,gf,inh}__mask`, `e361c241f55adb43` to `88021024ea1e6fd6`): the mask is now the whole-block mask (`:all`), the intended F4-15b semantic; a listed move in `test/fields_identity_records.jl`, a hard behavior record, re-recorded. On Julia 1.12.6 the rest of the F2 records are unchanged; on 1.13.3 the fingerprint records move with the toolchain (D-158); the behavior records (digests, n) do not. Tests changed: lib/LatticePDE/test/coarse.jl (the hand twins read free means, the mask's kind only on whole blocks; the masked-node test is "whole block only"; a new testset for conservation, one blended node per stepper, f = 0 bitwise, complementary masks and the ODE path); test/fields_jiang.jl (the independent inhibitor oracle, review should-fix 2); lib/LatticePDE/test/device.jl (the twin's moving-mask inputs follow the free means; its inputs are renamed cf1/cf2/csv, since unseen_loop.jl's plain `sv`, interned before device.jl runs, drops `input = true`); test/fields_coarse.jl (the two Majority expectations become the whole-block mask: of B's blocks only (3, 3) is covered whole)

## D-276 The F3-12a device problem seeds the port's `V₀ = 9.0`: at the model's `V₀ = 100.0` the box has no medium left and the steady solve has no state (2026-11-13; user ruling 2026-11-13: option 1, add `:V₀ => 9.0`)

- **What.** In `test/gpu.jl`, the F3-12a problem (`MERKS`, which is `MerksVasculogenesis`, on `merks_state()`'s `(12, 12)` lattice, `T = Float32`, `QuasiSteady()`) now binds `:V₀ => 9.0` beside `ownership` and `kind`. That is `MERKS_PORT_P.V0` (`test/ports/models.jl:40`), the value `symbolic_merks_problem` already passes on the same basis (`test/ports/symbolic_models.jl:32`). `L` stays the model's 50.0. One test file changes, `test/gpu.jl`; no `src/` line changes, and `test/fields_implicit.jl` is untouched.
- **Why the model's value has no steady state here.** `MerksVasculogenesis` sets `V₀ = 100.0` and `L = 50.0` (`lib/PottsModels/src/merks.jl:95-97`), and its chemoattractant is `Dt(C) ~ Dc * Δ(C) + σc * cell(t, x, y) - δc * C * ecm(t, x, y)` (`:17`). Two cells that target 100 sites each want 200 sites of a closed 144-site box, so they fill it (the measured end state is 72 + 72 = 144) and `ecm`, the medium, reaches 0. The decay term then vanishes at every site, and the steady equation is `Dc * Δ(C) = -σc` on the cell sites with zero flux on the closed box's faces: summed over the lattice that reads `0 = -σc * N_cell`, which is inconsistent, and the operator has the constant null space besides. The library's own message names the mechanism: "the steady solve made no real reduction: a region has no decay and no fixed value, so its steady state is not unique".
- **It is the configuration, not the device.** ROCm at `0e550762`: the GPU group's `symbolic models on the device` is 38 of 39, the failure at `test/gpu.jl:52` (`~/lpwork/int2-gate/ci-parallel-logs/GPU.log`), after "the linear solve reached its budget 15 times so far" and "the solve failed in the field step of MCS 18 (t = 17.0)". The CPU at the same configuration (`diag-gpu49c.log`, section A, 14 runs): 12 end `ConvergenceFailure` between MCS 14 and 20 with `ecm end = 0`, the other 2 end `StalledSuccess` with one `ecm` site left. The device at the same configuration (`diag-gpu49.log`, 12 runs): 11 `ConvergenceFailure`, 1 `StalledSuccess`, and the window-by-window trace puts `ecm` at 0 sites from MCS 18, the field at 1.054e5 with `rnorm/bnorm = 351.4` in that window and `budget = 15` of 20 solves. The two paths differ in which MCS dies, not in whether the problem is well posed.
- **The evidence for `V₀ = 9.0`.** `diag-gpu49c.log`, with the model's `L = 50.0`: 7 of 7 seeds pass on the CPU (section B2) and 7 of 7 on ROCm (section C2), each `field = Success`, `mcs = 20/20`, `ecm end` 119 to 122 of 144, `c` between 0.165 and 0.231, volumes 11 to 13. `L = 10.0` passes 7 of 7 on both as well (B1, C1), so the result does not depend on the choice of `L`. The 12 seeded cells a 12² box can hold are all that `V₀ = 9.0` asks for, so the medium survives the run.
- **The budget warning is incidental, and `test/gpu.jl` does not assert it.** That assertion reads `retcode`, finiteness, nonnegativity and `maximum > 0`. The 15 counted hits in the failing run are a symptom of the emptied `ecm`, not coverage of the accepted-budget path, and that path keeps its tests where it is the point: `lib/LatticePDE/test/quasisteady.jl:179` (a budget of 2 PCG iterations on 32²: `sc.status === :budget`, `sc.rnorm < sc.bnorm / 2`, `retcode == Success`, `s.stats.budget > 0`) and the island's `:floor` case below it. `diag-gpu49c.log` carries 21 "reached its budget 1 time so far" warnings and attributes none of them to a section, so this entry does not claim the new configuration is free of budget hits.
- **What is not changed.** The F3-08 `BackwardEuler` problem at `test/fields_implicit.jl:264` keeps the model's `V₀ = 100.0`: a transient stepper stays anchored, since a step does not ask for a unique steady state, and it passes. Whether it should also take the port's value is a separate question for the user.
- **What is lost.** Nothing that was asserted. `test/gpu.jl` still covers the steady stage's device runtime and status handling, now at a configuration that is well posed. The failing configuration was an incidental consequence of the model's default target volume, which no test named.

## D-277 The D-051 scanner resolves its JuliaSyntax kind names at run time: 1.13 spells a macro name as `macro_name` around an `Identifier` (2026-11-13; user ruling 2026-11-13: option 1, exact parity across 1.12 and 1.13, without `StrMacroName` or `CmdMacroName`)

- **What.** `test/qa.jl`'s `_privileged_hits` (D-051 R0) no longer names its kinds with `@K_str` at parse time. `_js_kind(name)` resolves a kind name at run time and yields `nothing` where this Julia does not know it, and the walk uses `_K_IDENT`, `_K_STRING`, `_K_MACRO`, `_K_MACRO_NODE` and `_K_DOC`. A macro name is matched either as a `MacroName` leaf (1.12 and earlier) or as a `macro_name` node (1.13 and later), and a hit inside one gets its `@` back (`_macro_text`), so an allowlist key is spelled `@name` on both versions. `_DENY`, `_tokens`, `_denied`, `test/privileged_allow.txt` and every `src/` file are unchanged.
- **Why.** `test/qa.jl` did not load on Julia 1.13.3: `ERROR: LoadError: unknown Kind name "MacroName"` (`~/lpwork/int2-gate/ci-parallel-logs-0e550762/Potts.log:1010`), thrown by `Base.JuliaSyntax.Kind(s::String)` while expanding `JS.K"MacroName"` (`base/JuliaSyntax/src/julia/kinds.jl:46-47`, through `@K_str`). Julia 1.13 removed that kind and re-spelled the construct: on 1.13.3 `@merks_macro x` is `macrocall > macro_name > leaf Identifier val=:merks_macro`, where 1.12.6 has `macrocall > leaf MacroName val=Symbol("@merks_macro")`, and `Mod.@merks_macro` nests the same way under a `.` node in both (`diag-qa-ast.log`). The two spellings carry the name differently, which is why one text already holds the `@`.
- **Parity, measured.** `~/lpwork/int2-gate/diag-qa-edit.log` extracts this block (qa.jl lines 152 to 201) from the edited file and runs it under 1.13.3 and 1.12.6: `_K_MACRO = nothing`, `_K_MACRO_NODE = macro_name` on 1.13.3 and the reverse on 1.12.6, exactly one of the two resolving; `@merks x` and `Mod.@merks x` both report `(1, "@merks")`; a plain string reports `merks`; a docstring and a non-denied macro report nothing. Both versions then find the same single hit over the four core trees, `src/compile.jl:313` (`"@on_copy updates assign at a site or cell, …"`), and it is allowlisted. `diag-qa-ast2.log` is the same scan with every hit printed, `1 hits, 0 not allowlisted` on both versions, with and without the string and command macro kinds.
- **Not added.** `StrMacroName`/`StringMacroName` and `CmdMacroName` are still not scanned. The old walk named `Identifier`, `String` and `MacroName` only, so this is parity with what the scan has always covered, not a narrowing: a form like `merks"abc"` and its command twin were never scanned for a model name. Scanning them would be a new check, not a port of the old one, and the ruling keeps it out.
- **The rest of the file.** With the replacement in place `test/qa.jl` runs past this point on 1.13.3 (`diag-qa-rest.log`): `QA: no model-named code` 4 of 4, `QA: ExplicitImports (Potts)` 5 of 5, the raw host transfer check 1 of 1, Voronoi 2 of 2 on each of its three grids, and Eden and Splits 2 of 2 on each.
- **What is lost.** Nothing. Both versions report the same hits, with the same texts on the same lines, and the allowlist keys are unchanged.

## D-278 F3-17 takes its own operating point, and F3-23 r1 reads D-271's lockless checkerboard (2026-11-13; user rulings 2026-11-13: yes to `gpu_fc_op()` beside `fcomp_op`, and option 1 for the ROCm `F3-23 r1`)

- **The operating point.** `test/fields_components.jl`'s `fc_op` becomes `fcomp_op` at all nine of its uses (line 79's definition, the `fc_run` default, and the seven call sites), with no change in behavior. `test/gpu.jl` gains `gpu_fc_op() = [ownership => fc_sigma(), kind => [:A, :B]]`, which is `test/fields_coarse.jl:94`'s operating point, and uses it in F3-17 and in review r1 N1. The reason: under `test/shared/device_only.jl` the two files' top-level definitions both run in `Main`, and `test/potts.jl` includes `fields_coarse.jl` (line 33) before `fields_components.jl` (line 35), so the later `fc_op` (a `(12, 10)` lattice with one kind, `:A`) is the one F3-17 was reading, in place of the `(16, 12)` two-kind operating point that `FcMix` needs. The second definition is the overwrite `--warn-overwrite=yes` reports. A private `gpu_fc_op` makes `test/gpu.jl` independent of that include order.
- **The ROCm alignment.** `F3-23 r1` no longer asserts that two device runs, or a device run and the CPU, are bitwise equal in full. Under D-271's lockless `CheckerboardCPM` the per-copy `commit_surface!` adds `Float32` deltas atomically across concurrent blocks, so `cell.surface` moves in its low bits between runs, and a lockless ROCm trajectory diverges from the CPU's. What the test asserts now, in `test/gpu.jl`'s F3-23 r1 testset: the weighted surface and the cluster surface agree with a recount from `σ` (`CorePotts.recompute_surface` and `recompute_cluster_surface`, `rtol = 1e-5`, the check `test/cell_sums.jl:78-82` makes on the host), unconditionally, and the lifecycle divided more than 100 times in each; the cross-run and cross-backend bitwise equalities are made where the lockless `σ` itself agrees (a differing `σ` is logged with `@info`, naming D-271's lockless order, rather than asserted); and the CPU's two lifecycle planners are compared to each other in full, `@test hh == h`, which D-271 does not touch because the CPU has no concurrent blocks.
- **What is kept on the CPU, unchanged.** The unconditional bitwise checks at 1, 4 and 8 threads stay in `test/cell_sums.jl`: `@test got[1:3] == one[1:3] && got[4:6] == one[1:3]` (line 49), `@test one[4:6] == one[1:3]` (56), `@test first(cs_r1_digests()) == r1` (62) and `@test first(cs_r1_digests(; host = true)) == r1` (67), so the fixed-point sums are still pinned to the bit where they are deterministic.
- **What is lost.** Three assertions that D-271 invalidates rather than any behavior: `@test a == b` for two ROCm runs, `@test allequal(conv)` over five ROCm `@convert` runs, and `@test hh[1:4] == a[1:4]` for the CPU's host planner against ROCm. Each becomes conditional on the `σ` it depends on, or is replaced by a recount from `σ`. The ROCm tracker check is now a tolerance (`rtol = 1e-5`, a few `Float32` ulps) instead of a bit comparison, and the recount is the stronger statement, because it rebuilds the sum from `σ` rather than trusting the increment.
- **Pins.** No frozen pin moves and no `src/` line changes; `test/cell_sums.jl` and `test/cell_sums_models.jl` are untouched, so the CPU-side record of the fixed-point sums is the same.

## D-279 The `p6_0bb_ab.jl` stub is one `let` block and its skip list is `skips`: Julia 1.13 left the read on `Base.skip` (2026-11-13; user ruling 2026-11-13: option 1, and option a for the gate)

- **What.** In `benchmark/test/p6_0bb_ab.jl`, the timed child built from `const STUB = raw"""…"""` is now one `let` block, from `sd = ENV["STUB_DIR"]` through the closing `println("TC 500100 1048576")`, and its skip list is `skips` instead of `skip` (the two lines that assign and read it). The generated script's stdout is unchanged: the same `TC`, `ABR`, `ABSKIP` and `DISTURBED` lines, in the same order, on Julia 1.13.3 and 1.12.6.
- **Why.** `benchmark/test/p6_0bb_ab.jl` failed in the benchmark tooling step of the gate (pueue `1734`, `G-BENCH EXIT=1`): its 190 assertions came to 136 pass, 47 fail, 7 error, and every failure reads the timed child's output. The child, a flat top-level script at that point, ended with `ERROR: LoadError: MethodError: no method matching iterate(::typeof(Base.skip))` at its `"$c.$v" in skip` line, after `Warning: Assignment to 'f' in soft scope is ambiguous because a global variable by the same name exists`. `ab.jl` then reported `harness error: timed run in …/base failed (exit 1)`, the test's `st == code` read `4 == 0`, and the verdict assertions had no lines to find.
- **The mechanism, measured in isolation.** A runtime-conditioned top-level `if/else` is a soft scope. On 1.13.3 an assignment there to a name that Main imports from Base (`skip`) does not shadow the import for a later read in the same block, so the read resolves to the function `Base.skip` and `in` fails inside `iterate`. The same shape with a name Base does not export (`zz`, and `skips` after the rename) binds and reads normally, and the same `skip` shape exits 0 on 1.12.6, so this is the name, not a general soft-scope escape (`diag-stubmin.jl`, pueue `1744`: the `zz` control exits 0 with `read: true`, the `skip` case exits 1 with the `iterate(::typeof(Base.skip))` error, and the 1.12.6 run of the same file exits 0 for all cases).
- **The two changes, separated.** Run over this file's own `STUB` text, extracted at run time (`diag-stub.jl`, pueue `1741`, both versions): as written, 1.13.3 exits 1 with the `Base.skip` error plus the `f` warning, and 1.12.6 exits 0 with the warning; renaming `skip` to `skips` alone gives exit 0 on both versions but leaves the `f` warning; wrapping the body in a hard scope alone gives exit 0 on both and removes the warning; the two together give exit 0 on both with no warning. The ruling takes both, so the child is warning-free as well as correct.
- **Not frozen.** `benchmark/test/p6_0bb_ab.jl` is in the "Not frozen, updated" list (DECISIONS.md:4841), so this edit needs no separate frozen-file approval; it is logged here. `benchmark/test/p6_0s_v7_tooling.jl` is frozen and is not touched: it passed 32 of 32, 0 fail, 0 error, in 1m06 on 1.13.3 when run alone at `12432c45` (pueue `1738`), with its Metal part taking the expected skip on a machine without Metal.
- **The gate.** Option a: the library and suite tests are unchanged by this entry, so the new head reuses the parallel results obtained at `12432c45` (pueue `1733 g-parallel`: `PottsModels` shards, the GPU group, `Potts`, and the `LatticeFields`+`LatticePDE`+`CorePotts`+`MakiePotts` chain) and re-runs only the benchmark step and the steps after it.
- **What is lost.** Nothing. The child's behavior on a Julia that had no such clash is identical, and the soft-scope ambiguity that produced the warning is gone rather than suppressed.

## D-280 TS1c compiles the host setup once via `Base.@nospecializeinfer` and keeps generated code closure-free (2026-11-12; post-review follow-up on `lp/ts1c`)

- **What.** `CorePotts._init` (`lib/CorePotts/src/problem.jl:380`), `_remake` (`lib/CorePotts/src/problem.jl:196`), `_problem` (`lib/CorePotts/src/problem.jl:50`), and the Potts remake hooks (`src/problem.jl:309, 322, 1291, 1335, 1365`) take `prob`, `info`, `alg`, and setup arguments under `@nospecialize` and `Base.@nospecializeinfer` so the host setup infers and compiles once per session rather than per model, while `step!` and the kernels stay specialized.
- **Accepted tradeoff (`PottsIntegrator` return inference).** Because `_init` sees `prob::PottsProblem` (`UnionAll`) rather than a concrete model specialization, the inferred return type of `init(...)` widens to the abstract `PottsIntegrator` (`lib/CorePotts/src/problem.jl:255`). This is the deliberate price of the compile reduction (`win-w1.txt` on Julia 1.12.6: TTFR `first_run` `4.53/4.55 -> 2.81/2.82 s`, `remake_run` `0.990/0.987 -> 0.834/0.833 s`, `m1` session `57.5/57.6 -> 44.6/44.6 s`); warm `step!` remains allocation-free and flat in timings.
- **QA allowlist (`Base.@nospecializeinfer`).** `Base.@nospecializeinfer` is documented in Base without a `public` export, so `Symbol("@nospecializeinfer")` is allowlisted in `COREPOTTS_NONPUBLIC_QUALIFIED` (`lib/CorePotts/test/qa_tests.jl:29-30`) and `POTTS_NONPUBLIC_QUALIFIED` (`test/qa_tests.jl:230`), verified across Julia `1.12.6` and `1.13.3` CI.
- **Triage of untouched methods.** Three functions named in the TS1c plan stay specialized: the `PottsIntegrator` constructor (`lib/CorePotts/src/problem.jl:255`, which builds the concrete type), `_problem_function` (`src/problem.jl:346`, which builds model-specific code), and `run_lifecycle!` (`lib/CorePotts/src/lifecycle.jl:409`, a per-model host call outside the setup bottleneck).
- **Closure-free generated code (`"QA: generated edge and lifecycle code has no closure heads (TS1c)"` at `test/qa_tests.jl:390-394`).** `generated_code` expressions and discrete tick expressions are scanned in `test/qa_tests.jl` (`_qa_closure_heads`, excluding the outer `(args...) -> body` wrapper) for inner closure, generator, and comprehension heads (`:->`, `:function`, `:do`, `:generator`, `:comprehension`, `:typed_comprehension`) so downstream precompilation (`PottsModels`) never sees opaque closures.

## D-281 TS-H PR A: SciML test-harness conventions (`H1`–`H4`, `H6`, `CONTRIBUTING.md`), and Julia 1.10 LTS out of range (2026-11-14; user-approved choices for TS-H PR A)

- **H1 (Declarative `test_groups.toml` + `GROUP=<Sublib>_<group>` forwarding + `--check-bounds=auto`).** `test/test_groups.toml` and `lib/*/test/test_groups.toml` declare named groups. Julia reads only `in_all`, `group`, and structural routing fields (`sublib`, `tags`, `exclude_tags`); CI workflow fields (`versions`, `os`, `runner`, `num_threads`, `timeout`, optional `continue_on_error` never `true` on core groups) remain metadata only. `test/runtests.jl` supports `GROUP=<Sublib>_<group>` forwarding, throws `ArgumentError` on unknown groups, and passes `--check-bounds=auto` in `run_group` when `--check-bounds` is unset.
- **H2 (Public API docstrings + `Docs.undocumented_names` + extension QA).** Undocumented public API symbols across `Potts`, `CorePotts`, `LatticeFields`, and `LatticePDE` are documented, `docs/src/api.md` adds `Potts.Fields` and `Potts.LatticePDE` `@autodocs` sections, and the QA suites assert `Docs.undocumented_names(...; private = false)` and loaded `Base.get_extension` checks.
- **H3 (Separate Docs CI workflow + `doctest = true`).** `.github/workflows/docs.yml` builds docs and runs doctests on `push` to `monorepo` and `workflow_dispatch` under concurrency group `docs-${{ github.ref }}`, separate from `ci-${{ github.ref }}` so docs failures do not cancel or mask test failures. `docs/make.jl` adds `Potts.LatticePDE` to `modules`, enables `doctest = true`, and keeps `linkcheck` disabled.
- **H4 (Non-gating CI coverage summary).** `.github/ci/parallel.sh` passes `--code-coverage=@$ROOT` when `POTTS_CI_COVERAGE=1` only for the fast/compile CPU groups (`Potts`, `LatticeFields`, `LatticePDE`, `CorePotts`, `MakiePotts`). `.github/ci/coverage_summary.jl` merges per-worker `*.jl.<pid>.cov` files per source line using Julia stdlib only, prints per-package totals, writes `$GITHUB_STEP_SUMMARY`, and cleans `.cov` files under `continue-on-error: true` in `.github/workflows/ci.yml`. `PottsModels` (`TS0-audit.md`: >9000 s under coverage) and `GPU` remain excluded.
- **H6 & LTS decision (Julia 1.10 out of range; scoped `1.12` workflow).** Every workspace `Project.toml` declares `[compat] julia = "1.12"`, which places Julia 1.10 LTS explicitly out of range without widening compat. `.github/workflows/compat-1.12.yml` adds a scoped Julia `1.12` lane (`+1.12`, falling back to installed `+1.12.6`) triggered only on weekly `schedule` and `workflow_dispatch`, pinned to cores `0-11,16-27`, using separate manifest lock `$HOME/potts-ci/Manifest-1.12.toml`, and running `GROUP=Potts` plus `GROUP=PottsModels` (3 shards).
- **Formatting audit & `CONTRIBUTING.md`.** A read-only `JuliaFormatter` (`2.14.0`, `style = "sciml"`) audit on `35b61d3a` found 595 of 644 `.jl` files unformatted and `JuliaFormatter` absent from workspace `Project.toml`s, so TS-H PR A adds no mass reformatting or gating formatter CI check. Root `CONTRIBUTING.md` documents `test_groups.toml`, `GROUP=<Sublib>_<group>`, `test/dev.jl`, QA checks, `--check-bounds`, `.JuliaFormatter.toml` for edited files, and `@test_broken` issue bookkeeping.

## D-282 Wave T2: Post-Option-D pin replacements, property oracles, `TS1-*` cleanups, and nightly determinism (2026-11-14; user-approved `lp/t2` on top of `eaefe6a1`)

- **Property, oracle, and determinism suites (`D1`–`D6`, `R0`, `R4`, `R8`).** Added `test/shared/props.jl`, `test/fingerprint_properties_tests.jl` (sensitivity/invariance and negative controls `P6.0aq`, `P6.0ar`, `P6.0p`, `P6.0c2`, `F4-E15`), `test/determinism_tests.jl` (`D1` same-session replay, `D2`/`D3` fresh-subprocess and model-definition-order independence, `D5` structural scan for session/path/objectid leaks), and `test/fields_reference_tests.jl` (`R4` naive `Symbolics.substitute` reference evaluator including coupled cell-field feedback). Extended `lib/CorePotts/test/oracle_core.jl` and `lib/CorePotts/test/oracle_tests.jl` (`D6` Philox4x32-10 KAT and address keying, `skip_interior`, multi-block checkerboard, copy direction, `Closed`/`Periodic`), `test/oracle_tests.jl`, and `test/solvers_tests.jl` (`R8` canonical solver-spec strings, Fourier `stable_substeps`).
- **Residual pin replacements and dead `_EulerUpdate` removal.** Removed dead `_EulerUpdate` from `src/fields.jl` and replaced `REFERENCE[(name, s)]` and fixed V-cycle count pins (`steady! == 7`/`6`) with mesh-independent multigrid contraction checks, `ImplicitSetup` table coverage, and `CheckerboardCPM` `Repeat` split-vs-plain invariance across `lib/LatticeFields/test/solvers/{convergence,deflation}_tests.jl`, `lib/LatticeFields/test/solvers_gate/pg4_tests.jl`, `lib/LatticePDE/test/precond_tests.jl`, `test/{fields,fields_implicit,fields_steppers,fields_coarse,fields_couple,cell_sums}_tests.jl`, and `test/cell_sums_models.jl`.
- **Former-frozen `PottsModels` test improvements & public DSL guardrail (`U5`, `U7`, `TS1-9`, `TS1-10`).** Updated `lib/PottsModels/test/reproductions/15_openvt_package.jl` (`TS1-10` self-contained temp `git init` fallback for non-git checkouts), `p6_0u_components_gaps.jl` (`TS1-9` warning isolation), `p6_0ag_ode_expand_all.jl` and `p6_0x_gather_ode_alloc.jl` (`Rodas5P` cell-ODE oracle over recorded `σ`), `p6_1a5_voronoi_shapes.jl` (Lloyd hand-recompute), `papers.jl` (`U7` statistical power alignment), and removed stale `"frozen"` comments across `01_merks_*`, `04_foam_kb_scan.jl`, and `15_openvt_*`. Kept `DSL_NAMES` in `lib/PottsModels/test/guardrails.jl` (`U5`) as an explicit public DSL surface guardrail (SciML-aligned alongside `ModelingToolkit`/`SciMLBase`), with scoped `DSL_KEYWORDS` inspection.
- **`CorePotts` QA & `MakiePotts` golden-free visuals.** Added `Aqua` and `check_allocs` checks in `lib/CorePotts/test/qa_tests.jl` (zero allocations on `_phase_conflict!` and `block_stay!`; `checkerboard_mcs!` allocations restricted to `KernelAbstractions` or Base scheduler frames collapsed at `multiple call sites @ unknown` with zero `CorePotts` frames). Deleted `lib/MakiePotts/test/reference/makiepotts-v02.png` and `lib/MakiePotts/test/visual_regression.jl`, replacing them with golden-free pixel property checks in `lib/MakiePotts/test/visual_regression_tests.jl` wired into `lib/MakiePotts/test/test_groups.toml` (`visual` group).
- **`TS1-2`, `TS1-4` (`H5`), and nightly cross-build determinism (`U8`).** Added `POTTS_TEST_ORDER` (`default`/`reverse`/`random[:seed]`) in `test/shared/rti.jl` (`TS1-2`), kept threaded execution in a single isolated `-t 4` subprocess in `test/cell_sums_tests.jl` (`TS1-4`, leaving `num_threads` execution out of `test/runtests.jl` per SciML practice), and added `.github/workflows/determinism-nightly.yml` (`U8`) to run `tools/fingerprint_compare.jl` against a fresh primary depot and `git archive HEAD` checkout (`all 10 fingerprints agree`).

## D-283 Wave T3a: convergence orders, SciML conformance, statistical rigor, `GROUP=GPU`, `[Multithreaded]`, unified QA, and Runic CI (2026-11-15; user-approved `lp/t3a` `e7c1e649` on top of `d8a1744e`)

- **Convergence orders, SciML conformance, and generic number types (`TS2-1`, `TS2-2`, `TS2-7` / `Q7`).** Added shared `observed_orders` / `observed_order` helpers in `test/shared/convergence_helpers.jl` with spatial/temporal order and multigrid mesh-independence tests across `lib/LatticeFields/test/solvers/convergence_tests.jl` and `lib/LatticePDE/test/convergence_orders_tests.jl`. Added SciML conformance tests across `lib/LatticeFields/test/problems/sciml_conformance_tests.jl`, `lib/LatticePDE/test/sciml_conformance_tests.jl`, `lib/CorePotts/test/sciml_tests.jl`, and `test/potts_tests.jl`. Exercised `Float16`, `BigFloat`, and `Dual` on field/PDE paths (`lib/LatticeFields/test/problems/types_tests.jl`), explicit `Dual` refusal messages on `CorePotts` (`lib/CorePotts/test/corepotts_tests.jl`), and `Float32` frames on `MakiePotts` (`lib/MakiePotts/test/makiepotts_tests.jl`).
- **Statistical rigor and `Main.PottsStats` deduplication (`TS2-4`, `TS2-5`, `U7`).** Replaced shared `@testsetup` statistical helper includes with process-wide `Main.PottsStats` (`test/shared/stats_helpers.jl` and `test/shared/stats_body.jl`, mirroring `Main.PottsDevices`), avoiding `ReTestItems` multi-setup binding collisions across `GpuSetup` and `SymbolicSetup`. Upgraded non-frozen CPU/GPU/`PottsModels` statistical comparisons (`lib/CorePotts/test/gpu_tests.jl`, `test/gpu_tests.jl`, `test/symbolic_tests.jl`, `test/fields_boundary_tests.jl`, `lib/PottsModels/test/mechanisms.jl`) to two-sample Welch TOST (`alpha <= 1e-3`, `power = 0.9`) with empirical sample sizing and negative controls.
- **`GROUP=GPU` (`TS2-6` / `Q6`), `[Multithreaded]` (`H5`), and `D-322` clarification.** Routed `LatticeFields_gpu`, `LatticePDE_gpu`, `CorePotts_gpu` (retiring `test/shared/device_only.jl`), and `Potts_gpu` into `run_gpu_group()` (`test/runtests.jl`, `test/test_groups.toml`), with `PottsModels_gpu` opt-in (`lib/PottsModels/test/test_groups.toml`, `lib/PottsModels/test/runtests.jl`). Added `[Multithreaded]` (`num_threads = 4`, run in `.github/ci/parallel.sh` with `julia -t 4`) hosting `F3-23` 1-vs-4 thread digest parity and `cs_threaded_cb_invariants()` (`test/cell_sums_models.jl`, `test/cell_sums_tests.jl`), including `Global` veto invariance + negative control and the `prob.relations.surface` (`Moore(1)`) recount fix. Added a `D-322` note recording CPU checkerboard direct KernelAbstractions launch (`Exec` dropped) and `[Multithreaded]` separation.
- **Unified QA, offline `GitRunic` CI, and `MakiePotts` cleanup (`TS3-1`, `10 C`, `TS3-3`).** Consolidated 6-package QA helpers (`Aqua`, `JET`, `AllocCheck`, `ExplicitImports`, API docstrings, `:qa` tags) into `test/shared/qa_common.jl`; added `AllocCheck` (`"0.2"`) to `lib/MakiePotts/test/Project.toml`; folded `clean_install_smoke` into `GROUP=MakiePotts`; and deleted dead `lib/MakiePotts/.github/workflows/ci.yml`, `lib/MakiePotts/CONTRIBUTING.md`, and `lib/MakiePotts/test/clean_install_smoke.jl`. Replaced `.JuliaFormatter.toml` with `.github/ci/runic/{Project.toml,Manifest.toml}`, an offline `Runic.GitRunic` changed-files check in `.github/workflows/ci.yml`, and updated `CONTRIBUTING.md`.
- **Gate verification and frozen files.** All frozen `lib/PottsModels/test/{acceptance,reproductions}` files remain untouched. On `e7c1e649` (`pueue` `1782` + `1783`), all CI groups, ROCm device suites + DeviceIR scans (`CorePotts_gpu`: `123` kernels, `0` doubles, `55/55` covered; `Potts_gpu`: `634/634`), `--check-bounds=yes` (`LatticeFields`: `1701/1701`), `PottsModels_gpu` (`25302 pass, 13 broken`), benchmark tooling (`190/190`, `32/32`), `GitRunic` (`rc=0`), `manifest_diff` (empty), and `docs/make.jl` (`-t 4`) exited `0` (`0` failures, `0` errors).


## D-284 Wave T3b: compile hygiene, <= 700-line file/setup splits, warn-only CI telemetry, refusal upgrades, and TS3 final audit (2026-11-15; user-approved `lp/t3b` `561a7624` on top of `3af02433`)

- **Compile hygiene & `@potts_model` consolidation (`1A`, `TS2-8`).** Consolidated redundant test models via `@structural_parameters` (`18 -> 98`) and plain Julia parametric helpers (`624 -> 515` `@potts_model` definitions) without `eval`/`quote` model factories, lowering `GROUP=Potts` uncovered runtime from `71.5 min` (`TS0`) to `28 min 17 s`.
- **File and `@testsetup` splits (`2A`).** Split all oversized non-frozen test files so `0` non-setup test files exceed `700` lines across `test/` and `lib/*/test/`, with `160` domain-split `@testsetup` modules and `1178` isolated `@testitem`s (`0` frozen files modified).
- **Uncovered baseline, warn-only budgets, and mega-item splits (`3A`).** Added warn-only per-group wall-time telemetry in `.github/ci/parallel.sh` with `POTTS_CI_COVERAGE=0` as the uncovered baseline and `POTTS_CI_COVERAGE=1` for coverage reporting, and split mega-items in `test/fields_implicit_tests.jl` and `lib/LatticePDE/test/{implicit,numbers,groups}_tests.jl`.
- **Two-tier `@test_throws` and behavioral assertions (`4A`, `5A`, `TS2-3`).** Eliminated all `0` non-frozen bare `@test_throws Exception` calls in favor of specific error types with diagnosis and remedy assertions (`10` retained in frozen `PottsModels`), and eliminated all `0` non-frozen `string(generated_code(...))` / AST-grep assertions (`7` retained in frozen `PottsModels`).
- **Final audit & full Gate 1 + Gate 2 verification (`6A`).** Recorded `TS3-final-audit.md` scoring all 8 `TS-plan.md` criteria across all 6 packages. On `lp/t3b @ 561a7624`: Uncovered Gate 1 (`pueue 1789`) `exit 0` (`2318.16 s`; `Potts` `28m17s`, `GPU` `38m38s`, `PottsModels-1..3` `21m19s`/`18m38s`/`20m02s`, `LF` `4m25s`, `LP` `20m03s`, `CP` `4m14s`, `Makie` `1m10s`, `MT` `1m23s`); Covered Gate 1 (`pueue 1790`) `exit 0` (`2862.38 s`, `95.2%` total coverage across `118/133` files: `Potts 91.9%`, `CorePotts 96.8%`, `LatticeFields 96.8%`, `LatticePDE 98.2%`, `MakiePotts 94.6%`); Gate 2 (`pueue 1791`) `fail=0` (`GitRunic rc=0`, `manifest_diff`, benchmarks, `LatticeFields --check-bounds=yes` `1701/1701`, `PottsModels_gpu` `25302 pass / 13 broken`, `docs/make.jl`).

## D-285 TS tidy: the last pins and weak assertions in `lib/PottsModels/test` (2026-11-16; user approval 2026-11-16 of the SciML-practice proposal; branch `lp/ts-tidy` on top of `75539c99`)

- **Why.** The TS3 audit left the former-frozen PottsModels files untouched, citing `frozen.toml`, which D-275 had already deleted. What remained was one surface pin, recorded data hashes, bare `@test_throws Exception`, generated-code text checks and stale `@test_broken` gates.
- **The DSL surface snapshot is removed (reverses U5 of D-282).** `DSL_NAMES` and `DSL_KEYWORDS` in `guardrails.jl` failed on any added name or keyword. The new testset "DSL vocabulary is documented" requires every key of `Potts.DSL` to have a docstring bound to Potts's own name (a name Potts takes from Base, such as `rand`, does not count), or to appear in backticks in a Potts docstring or in `docs/src/manual`, with a control for each branch and a negative control. Keywords are no longer checked: a new keyword is reviewed in its constructor's signature (AUTONOMY §7.3). The surface is reviewed in the diff of `Potts.DSL` (AUTONOMY §7.3 updated). The check found two names documented nowhere: `minor_axis` (now in the `@divide` docstring and `manual/lifecycle.md`, as the same plane as `principal_axis()`) and `created` (now in the `@convert` docstring). It also found the docstrings of `Fresh` and `transfer` bound to the internal structs `FreshKind` and `ConvertTransfer`, so `?Fresh` and `?transfer` showed nothing; they now sit on the functions.
- **Recorded data hashes are removed.** `P615K_PINNED` in `15_openvt_d211.jl` held the sha256 of 11 committed run files. The test does not run the renders; it reads committed files, so the hashes pinned git-tracked data. The files are now only required to exist.
- **The 10 bare `@test_throws Exception` assert the observed type or message.** `p6_0o`: `FieldError` for `getmetadata`, `setmetadata` and `complete` on a `PottsSystem` (the container has no MTK `metadata` or `ps` field), `ArgumentError` for `toggle_namespacing`, `MethodError` for the five `compose` forms (a `StackOverflowError` passed the old check). `p6_0av`: `MethodError` for the `PottsProblem` and `solve` keywords, the message "unknown keyword `mcs_duration`" for `remake`. `p6_0b`: the message "`bond` is already declared as a relationship", through `@macroexpand` instead of `@eval`. `p6_3d`: the message "no keyword `contact_inhibited`".
- **Generated-code text checks are removed.** `p6_0k2` F6 (no `_nonzero(_nonzero(…))`) was cosmetic by its own record, and `_nonzero(::Bool)` is the identity. `p6_0as` C (no `var"#` in the temperature code) duplicated the same file's second-process test, which compares fingerprints and loads checkpoints across a perturbed session with negative controls.
- **Stale `@test_broken` gates are removed.** They marked features or records that have since landed: P6.4a1 `direction` (`P64R_SHEAR_READY` in `04_foam.jl` and `04_foam_kb_scan.jl`), P6.4b2 `spectral_exponent` and the observables, P6.15m `openvt_spread_compare` (`P615M_API`), P6.15d `write_openvt`, and the FULL records `data/01/full-01b-*`, `data/04/full-*`, `data/04/kb-scan-*` and `data/15/checkerboard-*`. A gate that was still in place would have reported a missing feature or record as Broken instead of failing. The two consortium-data tests (`openvt_analysis.jl`, `p6_15d`) use `@test_skip` when `OPENVT_MONOLAYER_REPO` is unset, as the other consortium tiers do, and fail if a set repository lacks the data or the machine lacks `unzip`. The four committed 04 runners (`reproductions/data/04/run_*.jl`) no longer read the removed `P64R_SHEAR_READY`. The remaining `@test_broken` are D-154 deviation rows, each listed in its record's `deviations.tsv`.

## D-286 Roadmap rulings: the field-compiler entries confirmed, no shims in ergonomics, no API snapshot, C11 after F5 and C10 (2026-11-16; user rulings 2026-11-16)

- **Provisional entries confirmed.** D-256 to D-270 and D-303 to D-309 are settled. The user's OKs of 2026-10-17 and 2026-10-19 were recorded only in the git-ignored `PottsWorktrees/lattice-pde/HANDOFF.md` §1; C10, which was to write them here, was stopped. Their headings now say "(confirmed, D-286)". The re-freeze entries among them record history only: the frozen mechanism is gone (D-275). The placeholder ids (D-C*, D-F2-*, D-F3-*, D-F4-*, D-INT-1 (now D-322)) keep their names for now.
- **Ergonomics (P6.E1 to P6.E10) follow D-254.** The section's rule "every API change keeps the old form working" is replaced: no back-compatibility shims before the paper; a change is a plain rename or removal with every caller updated in the same change.
- **P6.0z has no API snapshot.** Its "frozen public-API snapshot" acceptance is replaced by docstring coverage (`Docs.undocumented_names`) and clean Aqua and ExplicitImports, as in D-285. Surface changes are reviewed in the diff.
- **C11 is approved and waits for F5 and C10.** The order of the 2026-10-18 plan stands: F5 (polish) and C10 (field-compiler docs) come first, then C11 moves the paper models onto LatticePDE.
- **M4.1: the PDE discretizer is swappable.** A model author chooses it; Potts.jl's models use LatticePDE. A MethodOfLines backend stays an option, not a replacement.
- **M4.2: the SCDPotts parity check is dropped.** Reproduction 10 against the authors' 13,310-run data (P6.2b, D-142, D-143) replaces the planned Akeeb statistical parity against SCDPotts.
- **M5.3: the legacy repositories are archived; registration comes after the paper.**

## D-287 Conformance to SciML, MTK and Julia: the rulings, the exceptions and the fix batches (2026-11-16; user approval 2026-11-16 of every recommendation in `research/conformance/SUMMARY.md`)

- **The bar.** Every deviation from the SciML Style Guide, the MTK system and discretization interfaces, the SciMLBase common interface and Julia's conventions is fixed, or recorded here as an exception. An exception is justified only where SciML or MTK cannot express what a cellular Potts model needs. The four audits (`research/conformance/{mtk,scimlbase,style,julia}.md`, at 95eff001) merge into 87 findings (C-01 to C-87): 13 high, 36 medium, 38 low. The fixes replace F5 and run in eight batches, B1 to B8: correctness, MTK interface, SciMLBase integrator, renames, errors, structural, QA guards, style. Docs items go to C10.
- **Exceptions (CPM needs SciML/MTK cannot express).**
  1. X1: the lattice configuration (ownership, kinds, built-in cell properties) is not in MTK `unknowns`.
  2. X2: `PottsIntegrator` refuses `ContinuousCallback` and `VectorContinuousCallback` with an `ArgumentError`; time is the integer MCS.
  3. X3: `CPMAlgorithm` has no `abstol`, `reltol`, `dt`, `alg_order` or `isadaptive`; they are refused with an `ArgumentError` listing the accepted keywords.
  4. X4: no interpolation between saved MCS; `dense = false`; a non-saved `t` is an `ArgumentError`.
  5. X5: no `get_du` on `PottsIntegrator`.
  6. X6: the `@potts_model` sections `@kinds`, `@energy`, `@sweep`, `@before_mcs`, `@after_mcs` and `@on_copy`, and no `@continuous_events`. `@discrete_events` is not covered.
  7. X7: Potts extends the SciMLBase problem constructors and `JumpProblem` to refuse a `PottsSystem` early.
  8. X8: `CompiledPottsSystem` carries an energy and sweep payload; the wrapper otherwise conforms.
  9. X9: `PottsSolution` elements are state structs; `Array(sol)` and `sol[j, i]` are refused cleanly.
- **Upstream gaps (a second category).** Where no public upstream API exists (ModelingToolkitBase `get_unit`, `ParameterIndex`, `VariableTimeDomain` and `analytic`; Base internals; Krylov's vector type, reclassified as conforming in D-293; `jl_cpu_pause`), the use is a temporary exception, with an upstream issue filed by the user and an upper compat bound.
- **R1 Unicode.** Public names become ASCII as plain renames (D-254): `Δ`, `u.σ`, `:ΔH`/`accepted_ΔH`, and PottsModels' `β`, `γ` and `A₀` keywords.
- **R2 Style.** Repo-wide Runic (with a format check), the 92-column limit and closures on runtime paths are fixed in B8, after B4. Single-underscore private names, multi-letter type parameters and compiler-side closures stay as project style.
- **R3 Tests.** ReTestItems meets the guide's isolation intent and replaces `@safetestset`. D-281 stands (Julia LTS out of range). The PottsModels tests move to `@testitem` (C-64).
- **R4.** The `@generated tangent_on` (`lib/CorePotts/src/fields.jl:566`) becomes a plain method, proven by `@inferred` and AllocCheck. `CLAUDE.md` stays as it is.
- **R5.** `integ.u` becomes the live state (device arrays on a device). `current_state(integ)` stays the host snapshot. An A/B window is required.
- **R6.** Saving follows SciML: `save_everystep = isempty(saveat)`. A CPM state is a lattice, so a run warns when the estimated saved size is large (the 2026-10-26 out-of-memory failure). Every reproduction and docs run is checked to pass `saveat` or `save_everystep = false`.
- **R7.** `dt` moves to the `solve` keyword. Inside `PottsProblem`'s `field_solver` the MCS sets the window. `solve(ode)` with no algorithm defers to DiffEqBase's default unless a clock fixes the window.
- **R8.** `prob.seed` stays. `solve(...; seed)` overrides it, with `supports_solve_rng`. `backend` stays a documented keyword.
- **R9.** `LatticeSolution` stays, with `hasTime` fixed; the `sol[c]` layout is documented.
- **R10.** Only names unique to Potts are exported; the rest are `public`. Confirmed clashes (`parameters`, `shape`, `RK4`, `LegendEntry`) and layout words leave the export lists. `t`, `x`, `y`, `z` stay only in the opt-in `Potts.Fields` submodule.
- **R12.** F5-07 rides with B5. F5-03 rides with the LatticePDE rename commit in B4. F5-08 and F5-09 go to C10. F5-05 (`at2`) and F5-06 (per-field periodicity) are a feature batch after B8. F5-10 and F5-13 stay optional, with an `ab` window. F5-12 is a probe test in B7.
- **Follow-ups.**
  1. A time-free steady field solve (`solve` on a `LatticeProblem` with no time span) still returns `FieldSolution`. SciML returns a `SteadyStateSolution` there. B3 keeps the current form for now (coordinator ruling 2026-11-16).

## D-288 Conformance renames: the rulings on the name table (2026-11-17; user rulings 2026-11-17 in `research/conformance/SUMMARY.md`, "B4 rulings")

- **The name table.** `research/conformance/B4-renames.md` is approved with its recommendations. The renames are plain renames (D-254, D-286): every caller changes in the same commit, with no aliases or deprecations, except the DSL math aliases below.
- **DSL Unicode.** ASCII names are primary: `laplacian` and ASCII primes. `Δ` and `′` stay as aliases inside the DSL only. This amends D-254 for math symbols. Model parameter symbols stay as the papers write them.
- **`u.σ` becomes `u.ownership`.**
- **Layout words move** to an opt-in `Potts.Layouts` submodule, as `Potts.Fields` holds `t`, `x`, `y`, `z`.
- **Checkerboard keywords** are `inline_max_blocks`, `fused_lifecycle_max_sites` and `fused_lifecycle_max_cells`.
  Amended by D-343 (2026-11-27): `inline_max_blocks` is removed (one launch path on the CPU); the keywords are `fused_lifecycle_max_sites` and `fused_lifecycle_max_cells`.
- **C-87 is closed as conforming.** Only F5-03 remains of it: `PottsEntity`, `get_potts_entity` and the `potts_entity` option move from LatticePDE to Potts.
- **Solver keywords.** `inner` becomes `linsolve`, `rtol` becomes `reltol`, `budget` becomes `maxiters` and `restart` becomes `gmres_restart`. `precond` and `newton` are not renamed here. A later "solver composition" batch makes the device solvers LinearSolve algorithms, moves the preconditioner to LinearSolve's `precs` contract, and gives `nlsolve` a Newton object whose keywords mean what OrdinaryDiffEq's `NLNewton` keywords mean. It starts with a design check of the current OrdinaryDiffEq and NonlinearSolve interfaces and needs an A/B window.

## D-289 Parallel test gates on the PC: 55G and about 70% of the cores (2026-11-17; user ruling 2026-11-17, amended 2026-11-18)

- **The budget.** Test gates may use up to 55G of RAM in total (raised from 45G by user ruling 2026-11-18 after a 6-lane gate hit 45G and the slice stopped one `PottsModels` shard) and about 70% of the cores (20 threads, 24 with the GPU group). Each Julia process keeps its own 24G scope (D-248). The 55G cap is the user systemd slice `potts-gates.slice` (`MemoryMax=55G`, no swap); `~/potts-queue/julia-scoped.sh` puts a scope in it when `POTTS_SLICE` is set. If a gate still hits 55G, gates run 5 lanes at once instead of 6.
- **The runner.** `~/potts-queue/gate-parallel.sh <worktree> <logdir> [group...]` runs CI's lanes (`.github/ci/parallel.sh`): PottsModels as three shards, Potts, and LatticeFields, LatticePDE, CorePotts, MakiePotts and Multithreaded in one lane, with GPU optional. It precompiles once first and writes one log, one exit file per lane and a summary. A full round takes about 25 to 30 minutes instead of about 1.5 hours one suite at a time.
- **Limits.** No gate runs during an A/B window or alongside a CI run (both use cores 0-11/16-27). Cores 12-15/28-31 stay free. Small fixups still rerun only the affected suites or files.

## D-290 Solver composition, first pass: the lattice solvers are LinearSolve algorithms (2026-11-17; user rulings 2026-11-17 in `research/conformance/SUMMARY.md`, "Solver composition rulings")

- **Names.** All lattice solvers are `Lattice*`: `DevicePCG` and the SciML-path `LatticePCG` are one `LatticePCG`, `DeviceGMRES` is `LatticeGMRES`, and the stationary `Multigrid` is merged into `LatticeMultigrid` (one `LatticeMultigrid` type that is both a `SciMLLinearSolveAlgorithm` for stationary solves and a `precs` callable). These are plain renames with no aliases.
- **LinearSolve algorithms.** `LatticePCG`, `LatticeGMRES` and `LatticeMultigrid` take a `LinearProblem` through `init` and `solve!`. On a lattice field's operator (`Solvers.BoundOperator`, `public`, documented, with `mul!` and `*`) with `precs = LatticeMultigrid(…)` (symmetric, one cycle), `LatticePCG` and `LatticeMultigrid` use the field's `FieldSolver` as their cache and keep the iteration and V-cycle fused into one program. Any other `precs` (including `precs = nothing`) on `BoundOperator` or any other operator takes the generic Krylov.jl path. The owned steppers run each field's solve and the coupled FGMRES through these caches.
- **Preconditioners.** `precond` is replaced by LinearSolve's `precs` contract: `LatticePCG(; precs = LatticeMultigrid(…))` and `LatticeGMRES(; precs = LatticeBlockSolve(linsolve))`. `LatticeMultigrid` moves to `LatticeFields.Solvers` (Problems adds its method for `W` and `LatticeOperator`), and `LatticeBlockSolve` also supports `W` and `LatticeOperator` through `MGPreconditioner`.
- **Operator name.** The design's `LatticeOperator(backend, op)` is not used: `Problems.LatticeOperator` already names the whole-problem operator of a time-free system. The field operator is `Solvers.BoundOperator` (`public`).
- **Budgets.** An unset `maxiters` or `reltol` on `LatticePCG`, `LatticeMultigrid` or `LatticeGMRES` takes the solve's values (and `LatticeMultigrid` reads `cache.reltol`/`cache.maxiters` when `cycles = nothing`); the owned steppers give 8 (12 for jumpy stationary `LatticeMultigrid`) and 1e-6 (PCG/Multigrid) and 60 and 1e-6 (GMRES), as before. The fused plan unrolls one segment per iteration, so when LinearSolve's `maxiters` is unset (`length(b)`), the fused path uses a documented default of 8 (`12` for jumpy `LatticeMultigrid`) and enforces a cap (`1024`) with `ArgumentError`.
- **Owned solves allocate nothing.** `solve!` on a cache builds a `LinearSolution` and reads the status (`624` B in LinearSolve's outer `solve!` / `build_linear_solution`). The owned steppers call `Solvers.solve_owned!(cache)`, an internal zero-allocation (`0` B) variant on the same cache without building `LinearSolution`, so a warm step still allocates nothing.
- **Time-free problems.** `solve(lp, LatticePCG())` and `solve(lp, LatticeGMRES())` on a system's `LinearProblem` are LinearSolve solves on the operator's product; `LatticeMultigrid` as `alg` on non-`BoundOperator`s stays refused.
- **Canonical text and session binding.** `Problems.canonical` prints any `LinearSolve.SciMLLinearSolveAlgorithm` from its qualified type and fields (and functions by qualified type/fields, preserving `var"#..."` closure tags so `Potts._session_bound` marks closures session-bound and `BackwardEuler(; linsolve = KLUFactorization())`, `KrylovJL_CG(...)`, and function `precs` work in `PottsProblem` as in `LatticePDE`).
- **Pass 2 (`LatticeNewton`, `nlsolve`, host CSC factorizations).**
  - `LatticeNewton(; κ = 1 // 100, max_iter = 10, check_div = true)` replaces `newton` via `nlsolve` on `BackwardEuler`, `CrankNicolson`, `BDF2`, `QuasiSteady`, and is exported by `LatticePDE` and `Potts` (`public` in `LatticeFields.Problems`). Unsupported `NLNewton` keywords (`fast_convergence_cutoff`, `new_W_dt_cutoff`, `always_new`, `relax`, `predictor`) throw `ArgumentError` explaining why they are not honored (adaptive host loop with host waits and step-size control).
  - Under `nlsolve = nothing`, automatic mode (count from bounds, flip pass, infinity-norm `1e-3` test, `Success` + count + warning on budget hit) stays as before, and explicit `abstol`/`reltol` are refused with `ArgumentError` when no group uses `LatticeNewton` (on mixed problems, only `LatticeNewton` groups read them). Under `LatticeNewton(; κ, max_iter, check_div)`, the iteration matches OrdinaryDiffEq's `NLNewton` criterion: one global scaled RMS norm `ndz` over all active unknowns in the group (both row-by-row and `CoupledKrylov`) of `δ` weighted by `abstol + reltol * max(|uⁿ|, |u_k|)` (pre-update iterate `u_k = dst − δ`, exact apart from rounding and any final-iteration `lower_bound` clip) using `abstol`/`reltol` from `solve` (SciML defaults `1 // 10^6` and `1 // 10^3`, forwarded through both `LatticePDE` and `Potts` front ends; explicit-only CPM problems still refuse them under D-287 X3), damped rate `θ = max(0.3 * prev_θ, ndz / ndzprev)`, `η = θ / (1 - θ)`, `ndz < 1e-5` on iteration 1 (checked even when `max_iter = 1`), precision-limit check (`ndz ≤ 1`, leaving `prev_θ` unchanged as in `NLNewton`), `check_div` divergence check (`θ > 2` or precision stall with `ndz > 1`), and `η * ndz < κ`. It runs at most `max_iter` steps, aborts early once the group converges or fails (`STATUS_CODE == 2` breaks the host loop and closes `c.gate` across subsequent iterations/substeps of that failed window in both automatic and `LatticeNewton` modes), ends the run with `ReturnCode.ConvergenceFailure` on a budget hit when `check_div = true`, and accepts a budget hit as `ReturnCode.Success` (counted once per group per substep in `stats.newton_budget` and warned, unlike automatic mode's per-row count) while disabling divergence-growth aborts when `check_div = false` (non-finite norms still stop). Deliberate differences from literal `NLNewton`: type-faithful precision window `100 * sqrt(eps(T))` instead of `Float64` promotion via `0.3`, keeping the already-applied `ndz ≤ 1` update on precision-limit exit to avoid a third state buffer, and resetting `prev_θ` in `reset_cache!` (on `reinit!` and parameter/table/input/state writes). The field-row Robin reference comparison in `implicit_nonlinear_tests.jl` measures `r1rel = 1.28e-4` with the default `κ` and tolerances and `2.9e-5` with `κ = 1e-6`, `reltol = 1e-8`, `abstol = 1e-10`.
  - Concrete-`A` LinearSolve factorizations (`LinearSolve.needs_concrete_A(alg)`, including `KLUFactorization`, `UMFPACKFactorization`, and `LUFactorization`) assemble host CSC matrices from `BoundOperator` (`SparseArrays.sparse`, `convert(AbstractMatrix, A)`, and in-place `sparse_operator!` on row rebuilds), alias `r.lin.b`/`r.lin.A` on the generic path with `LinearAliasSpecifier(alias_A = true, alias_b = true)`, and reuse `FusedVCycle`'s `FieldSolver` across `precs` refreshes via `mg.engines`. Device backends refuse concrete-`A` algorithms and coupled `CoupledOperator` steady solves with `ArgumentError` naming matrix-free options.
  - With `LatticeNewton(; κ, max_iter, check_div)`, tightening `κ` or `reltol` restores the cross-grid tolerances (`lib/LatticePDE/test/crossgrid_tests.jl` at `1.0e-5`, `lib/LatticePDE/test/coarse_masks_tests.jl` at `rtol = 1.0e-9`, `lib/LatticePDE/test/implicit_nonlinear_tests.jl:328` at `1.0e-4` using `κ = 1.0e-6, reltol = 1.0e-8`), and `lib/LatticePDE/test/device_tests.jl` uses `LatticeNewton(; max_iter = 1, check_div = false)` for unchecked one-step ROCm vs host parity checks and `switch` `max_iter = 6`, `timed` `max_iter = 10`, and `adv` control `max_iter = 4` vs `5`.
  - Deviation from design note: `KLUFactorization`, `UMFPACKFactorization`, `LUFactorization`, `CHOLMODFactorization`, and `QRFactorization` in LinearSolve 5.18 only support `Float64`/`ComplexF64` sparse matrices; when `solver_type = :auto` or `Float64` on a `Float32` state, the concrete-`A` path assembles the CSC in `Float64` with `Float64` `b`/`u` buffers copied in and out (and refuses explicit `solver_type = Float32`), whereas pure-Julia factorizations (`PureKLUFactorization`, `SparspakFactorization`) assemble in `Float32` directly under `:auto`. No user ruling contradicted.

## D-291 A/B children compile in parallel and are timed one at a time (2026-11-17)

- **Measured bottleneck.** Serial A/B runs spent ~95% of CPU child time (`34.3/36 s`) and ~84% of ROCm child time (`69/82 s`) loading and compiling one side at a time:
  - CPU child (36 s): load 5.7 s + Tuple type-cache seed 1.3 s + build and compile 8 cases 27.2 s + timing 1.7 s (`36 s × 32 = ~19 min`, plus initial `warm` precompile and disturbance/round overhead = ~41 min observed).
  - ROCm child (82 s): load 7.4 s + Tuple type-cache seed 1.1 s + build and compile 8 cases 60.3 s (of which ~30.3 s is CPU-only `PottsProblem` construction and ~32.3 s is `fresh_integrator` + `timed_step!` GPU compile) + timing 12.9 s (`82 s × 32 = ~44 min`, ~46 min observed with `warm` and overhead).
- **Why fresh processes stay.** Reusing one process across rounds was rejected because fresh processes sample a real ~1% process-to-process offset: 8 fresh processes show CV 0.5–1.1% vs 0.1–0.9% for 8 repetitions in one process. Rotation, the two same-commit controls, the machine lock (`tools/exclusive.sh`), the statistics, and the verdict remain unchanged.
- **Protocol.** Before launching a round, `ab.jl` waits idle (`wait_idle`). It then starts all sides concurrently on distinct physical non-benchmark cores (`BenchMachine.compile_cpus`, cores `0-11` on the NucBox, never SMT siblings of the benchmark core `12-15/28-31`; peak memory `4 × 8G` with one A/B at a time in the `ab` lane). Each child (`benchmark/ab_one.jl --prepare`) loads packages, builds every `PottsProblem`, and (except on ROCm) seeds the Tuple type cache and compiles via one untimed `fresh_integrator` + `timed_step!` per case/variant, then runs `GC.gc()`, prints `READY <pid>`, and blocks reading stdin. Once all children are `READY` (within `--ready-timeout`), `ab.jl` lets parallel-compile heat settle (`2.0 s`, unconditional), acquires `tools/exclusive.sh`, and in the round's rotated order waits idle inside the lock, re-pins each child and all its threads (`taskset -a -cp`) to the benchmark core, sends `GO <cpu> <exclude_pids>`, collects `ABR`/`ABSKIP`/`DISTURBED`/`TC` until `DONE`, re-pins the finished child back off the benchmark core before closing stdin (where the child waits on `eof(stdin)` so exit/heap teardown runs elsewhere), waits for the child to exit inside the lock (and on ROCm waits for KFD teardown via `wait_kfd_clear`, marking the side `DISTURBED` if it times out) before starting the next side. After `GO`, each child checks start disturbances *first* (including its `0.5 s` `cpu_busy` sample) and then runs a `1.5 s` fixed burn-in (`1.5 s` spin + one untimed `fresh_integrator` + `timed_step!`) immediately before timing so every position starts at settled boost clocks.
- **ROCm KFD isolation and Tuple-cache exception.** Initial 8-round A/A validation with concurrent KFD contexts in `--prepare` exposed two `amdkfd` driver issues on `gfx1151`: intermittent `~3 ms` `hipStreamQuery` stalls (`spins = 28`) whenever `kfd > 1`, and a `pp_dpm_sclk` drop (`2900 MHz -> 715-1039 MHz`) as siblings exited, making position 4 ~2.4× slower (`graner` `98 -> 249`, `wortel` `62.5 -> 162`, `merks2008` `18.9 -> 44` ns/site). Therefore ROCm `--prepare` children defer `AMDGPU` loading (which opens `/dev/kfd`), Tuple type-cache seeding, and GPU kernel compilation until after `GO` inside the lock, and `ab.jl` waits for `/sys/class/kfd/kfd/proc` teardown (`wait_kfd_clear`) between sides, keeping `kfd = 1` during every ROCm timing while still parallelizing Julia load and `PottsProblem` construction (`~37 s` per side) before `READY`. This is an explicit exception to D-145 ("seed before build"): on ROCm `--prepare`, problems are built before the Tuple cache is seeded so all four sides can build in parallel without opening KFD (all four sides follow the same order, so the paired A/B is unaffected). Live, not-yet-timed sibling PIDs are passed in `GO <cpu> <exclude_pids>` (parent-PID ancestry exclusion is not used).
- **Initial 8-round A/As and core-stabilization fix (2026-11-18).** Clean 8-round A/As on `61908906` (`~/potts-ci/ab-par-aa3-ab-cpu.log`, `~/potts-ci/ab-par-aa3-ab-rocm.log`) gave:
  - CPU: `9 min` window (old `41 min`), `verdict: pass`, largest control deviation `2.16%` (old serial `1.35%`), largest control interval half-width `6.87%` (sequential intervals `±5–9%` vs old `±1–3%`), residual sequential position trend `pos1 -0.6%`, `pos2 -0.6%`, `pos3 0%`, `pos4 +0.9%` (`checkerboard` flat `±0.1–0.3%`).
  - ROCm: `30 min` window (old `46 min`), `UNREADABLE`, largest control deviation `4.04%`, half-width `7.91%`, position trend `pos1 -0.4%`, `pos2 -0.4%`, `pos3 0%`, `pos4 +0.8%`.
  - Measured cause: (1) `ab_disturbances()` (`cpu_busy(; dt = 0.5)`) slept `0.5 s` *after* the `250 ms` burn-in, dropping `cpu12` back to `2000 MHz` idle right before `graner_glazier_72.sequential` so `amd-pstate-epp` sometimes woke at `~4490–4700 MHz` instead of `~4915–5000 MHz` (creating `+7–9%` decaying episodes over the first ~1–2 s); (2) exiting children ran `~80 ms` of kernel heap teardown on `cpu12` (`dsys = +7..+8` jiffies); (3) after 4-core parallel compile (`Tctl` up to `90°C`), `cpu12` needed `>1.0 s` to finish its boost ramp. Moving `start_dist` before a `1.5 s` `ab_burnin!`, pausing `2.0 s` after `READY`, and re-pinning finished children off `cpu12` before closing stdin eliminated the teardown jiffies and brought `f12` to steady `~4915 MHz` before the first sample.
- **Targeted check position tables (4 rounds, normalized by round mean).**
  - CPU sequential (`graner_glazier_72`, `wortel_act_100`, `openvt_reference_100`, `akeeb_99x60`, `--no-warm`):
    - Before (`61908906`, round 2 `cpu28` disturbed): `pos1 0.9887`, `pos2 1.0107`, `pos3 0.9978`, `pos4 1.0029`, dev `2.89%`, half-width `4.72%`.
    - After (`verdict: pass`, 0 disturbed): `pos1 1.0012`, `pos2 1.0015`, `pos3 0.9968`, `pos4 1.0004` (`[-0.32%, +0.15%]`), dev `0.87%`, half-width `2.62%` (matching serial).
  - ROCm (`graner_glazier_72`, `merks2008_202`, `openvt_monolayer_100`): `ALL = pos1 1.0000`, `pos2 0.9968`, `pos3 1.0071`, `pos4 0.9961` (`graner_glazier_72.rocm`: `0.9978, 1.0030, 0.9972, 1.0020`), half-width `3.63%`, `pos4` trend removed (one `round 4 candidate` bimodal `sclk` jump at `pos3`, matching serial ROCm).
- **Final 8-round A/A (`aa4` on `b518b1df`, 2026-11-18) and default round counts.** Full 8-round A/As (`~/potts-ci/ab-par-aa4-ab-cpu.log`, `~/potts-ci/ab-par-aa4-ab-rocm.log`, against `lp-conf-b4`) gave:
  - CPU: `13 min` (old serial `41 min`), `verdict: pass`, largest control deviation `2.65%` from `graner_glazier_72.sequential` (half-width `2.97%`; pooled control-ratio SD `1.17%` vs `0.93%` and `1.82%` on serial runs), position means within `±0.15%` (`1.0007 / 1.0007 / 1.0001 / 0.9986`).
  - ROCm: `32 min` (old serial `46 min`), `verdict: pass`, largest control deviation `3.13%` (half-width `5.04%`) from the `merks2006_100.rocm` bimodal state (`~132.7` vs `~140.5 ns/site`), which is also seen under the serial harness (`8/32` slow runs in `aa4` vs `9/32` and `13/32` serial; pooled control-ratio SD `2.92%` vs `2.61%` and `3.49%` serial), position means `1.0013 / 1.0002 / 0.9983 / 1.0002`.
  - Per-checkout offset & caveat: `lp-conf-b4-abctl` reads `~1%` faster than `lp-conf-b4` on `graner_glazier_72.sequential` under both harnesses (`base-ctl/base` `0.9888` and `0.9928` serial, `0.9885` `aa3` and `0.9735` `aa4` parallel). The resolution comparison rests on one A/A per harness (`aa4` vs `solver-comp2` / `solver-comp`).
  - Default rounds: when `--rounds` and positional `[rounds]` are omitted, `ab.jl` defaults to `16` rounds on `cpu` and `8` on `rocm` and `metal`. Under the review's null bootstrap estimate, 16 CPU rounds lower the expected largest control deviation to `~1.1%` median (`~1.9%` p95, at or below the old 8-round serial harness) in `~25 min` extrapolated wall time (still well under the old `41 min` serial window); ROCm stays at `8` rounds because `merks2006` bimodality sets resolution in either harness and 16 rounds would exceed the old `46 min` window (`~60 min`). Explicit `--rounds` or positional `[rounds]` still overrides.
- **Compatibility.** `--serial` preserves the serial one-child-at-a-time path (waiting inside the lock before loading, one problem built and timed at a time); `--inprocess` is unchanged; custom `--child` scripts default to the serial contract unless `--parallel` is passed.

## D-292 Error tests check exception types and at most one identifying token (2026-11-16; amends D-284 and D-285)

- **Amends D-284 and D-285.** Error tests across the six packages assert only the thrown exception type (`@test_throws ArgumentError f()`, `PottsCompileError`, `IRError`, `DeviceTimeoutError`, `RecordingError`, etc.) plus at most one identifying token (a single key word or symbol name via a regex or substring match), rather than D-284's multi-part diagnosis-and-remedy message assertions or D-285's three message-string checks (`p6_0av_mcs_duration.jl`, `p6_0b_relationships.jl`, `p6_3d_merks_split.jl`).
- **Messages keep their guidance.** Error and refusal messages themselves still state both what is wrong and how to fix it; only the test suite stops pinning the phrasing so messages remain clear to improve without breaking unrelated tests.
- **Typed exceptions (`PottsCompileError` vs `PottsSolveError` vs `ArgumentError` rule).** Untyped `error(...)` and `ErrorException` calls across all six packages are replaced by:
  - `Potts.PottsCompileError` for Potts's own compile and lowering refusals (`mtkcompile(::PottsSystem)` and its passes: expression lowering, canonical key depth bounds via `_canonical_checked`, unit checks in `PottsDynamicQuantitiesExt`, field lowering from `LatticePDE`, boundary checks, Robin coefficients, update scheduling, ODE/algebraic template checks, `@initialization_equations` source checks, component binding, contact folds, and `_lower_inner` payload/component validation; `_located` wraps both `LatticeFields.IR.IRError` and field-lowering `ArgumentError` into a located `PottsCompileError`). User-visible change: compile/lowering refusals that previously surfaced as `ArgumentError` now throw `Potts.PottsCompileError`. Two boundaries keep their existing types: model-construction refusals before compile (such as `SymbolicUtils.promote_symtype` rejecting a non-`Bool` `ifelse` condition in `units_tests.jl`'s `:drive_bad_cond`) keep `ArgumentError`, and at `_mtk_compile_call` (`src/components.jl:480`), `ArgumentError` (and fatal exceptions) from MTK are rethrown unchanged while other MTK exceptions are wrapped as `PottsCompileError`.
  - `Potts.PottsSolveError` (`public PottsSolveError <: Exception`) for `Potts.anneal`, which returns a `CPMState` and throws on non-finite dynamics rather than returning a partial state. In-run adaptive ODE failures (`_AdaptiveODE` failing a substep inside `_run_phase`) report the failing integrator return code through `PottsStats.ode_code` and end the run (`integ.retcode`), matching `CorePotts`'s field-solve failure path rather than throwing.
  - `ArgumentError` (or precise Base types such as `DimensionMismatch` / `DomainError`) reserved for invalid arguments to public API functions (keywords, values, sizes, model/problem/solver constructors including `Adaptive` canonical parts and `_check_adaptive_draws` with `_located(...; compile = false)`, `remake`, `setp`, `observe`, `ode_system`, `initialization_system`, `compose`, `extend`).
  - One documented owned `Exception` subtype per remaining package (`CorePotts.DeviceTimeoutError`, `LatticeFields.IR.IRError`, `MakiePotts.RecordingError`).
  - `AssertionError` with a `"please report"` message for internal invariants unreachable in valid execution across all packages (checked statically in QA).
- **Catch discipline and behavior notes.** Control-flow `try/catch` and bare `catch` blocks are replaced by predicates, narrow typed catches that rethrow unrelated exceptions, and a shared `LatticeFields.isfatal(e)` (`public isfatal` in `LatticeFields` and `CorePotts`) helper at broad probe/diagnostic catches (`src/initialization.jl`, `lib/LatticeFields/src/problems/report.jl`, `lib/LatticePDE/src/steady.jl`, `lib/MakiePotts/src/frames.jl`) so non-fatal probe failures keep falling back while `InterruptException`, `StackOverflowError`, and `OutOfMemoryError` always rethrow. In `MakiePotts.render_frame_conformance`, removing the old catch sentinel also means a `frame_channel` method that returns `nothing` without throwing now reports `"channel must return RenderChannel"`.

## D-293 Structural conformance, part 1: initialization algorithm, Krylov vector, refusal dispatch, `@description` (2026-11-19; B6a under D-287)

- **`initializealg` (C-62).** `PottsProblem(sys, op, tspan; initializealg)` takes SciML's algorithms and applies them when the problem is built, because the state is initialized then. `init` and `solve` accept `initializealg` only as a no-op: the problem's own algorithm (no algorithm and `OverrideInit()` count as the same default) or `NoInit()`. Any other algorithm there is an `ArgumentError` that names the problem and `remake`. Overriding at `init` was not done: the operating point is gone by then, so the state could not be initialized again. `remake` keeps the algorithm with the problem: `remake(prob; u0)` reuses it, `remake(prob; u0, initializealg)` initializes the new state with the given one and keeps it, and `remake(prob; kwargs = …)` keeps it unless the new keywords set one. A new algorithm at `remake` without a new `u0` is an `ArgumentError`, since nothing would be initialized again, and the model validates the value whenever it is given. `initializealg = nothing` is stored as the constructor stores it: not at all. The 3-arg `show` of a problem lists it apart from the solve keywords. The algorithms map as follows:
  - `nothing`, the default, behaves as `OverrideInit()` and is unchanged.
  - `OverrideInit(; abstol, reltol, nlsolve)`: `nlsolve` replaces the built-in Newton and runs once from the guesses. `abstol` stops the solve, and a condition passes when its residual is at most `abstol`. `reltol` replaces the relative acceptance tolerance (default `1e-9`, D-158) against the size of a condition's terms.
  - `CheckInit()` checks the values the state is built with and throws `SciMLBase.CheckInitFailureError` when a condition fails.
  - `NoInit()` keeps the built values.
  - Any other value is an `ArgumentError`.
- **`CoupledVector` stays an `AbstractVector` (C-80, conforming; user ruling 2026-11-19).** Krylov.jl 0.10.12 types its workspaces and right-hand sides as `AbstractVector{FC}` (`fgmres!`), so the supertype stays. Element access throws an `ArgumentError` that points to `parent(v)`, the plain array of the values. This is conforming, not an upstream gap: device arrays (`CuArray`, `ROCArray`) are `AbstractVector`s that refuse scalar indexing too, and Krylov.jl is built for them; its solvers use whole-vector operations (`kdot`, `knorm`, `kaxpy!`), which `CoupledVector` implements. The supertype costs nothing at run time. No upstream issue is filed, and the compat `Krylov = "0.10"` is an ordinary bound, not an exception bound. This amends D-287's upstream-gap list, which named Krylov's vector type.
- **Problem-constructor refusals dispatch on the system alone (C-69).** The refusals of each SciMLBase problem constructor MTKBase extends, plus `JumpProblem`, are now methods on `(::PottsSystem, args...)` and `(::CompiledPottsSystem, args...)` in the plain, `{iip}` and `{iip, spec}` forms. They replace the 12-type `_ProblemArg` union. The plain `JumpProblem` is the one exception. JumpProcesses' `JumpProblem(prob, jumps…)` and `JumpProblem(prob, aggregator, jumps…)` take any `prob`, which made 56 Aqua ambiguities. Its refusal is therefore typed where a jump set, a jump or an aggregator never is, one method per type: `JumpProblem(sys, op, tspan, …)` with `tspan` a `Tuple`, `nothing` or an `AbstractVector` (MTK's form takes `Union{Tuple, Nothing}`), and `JumpProblem(sys, op)` with `op` an `AbstractArray`, `AbstractDict`, `NamedTuple`, `Tuple`, `Pair`, `Number` or `nothing`. Aqua reports no ambiguities. The other unions of four or more types are replaced in one of three ways:
  - One method per type: `_walk_statement` leaves, `_rule`, `_layer_kinds`, and the `_canonical_leaf`/`_canonical_container` traits.
  - Predicates: `_plain_number` replaces `Union{AbstractFloat, Integer, Rational, AbstractIrrational}`, and `layout(l, x)` takes any `x` and refuses an unknown target in `_layout_spec`.
  - Removal: the operator union in `_template_op` was redundant, because SymbolicUtils operators are not `Function`s.

  Behavior changes in two places. `layout` with an unknown target throws an `ArgumentError` instead of a `MethodError`. The refused constructors other than the plain `JumpProblem` now also refuse argument shapes the union did not list. The plain `JumpProblem` refuses the shapes above: a call with a 2-argument `op` that is a `Symbol`, a string, a character, a function or a bare symbolic, which the union listed, now reaches JumpProcesses' own `MethodError`.
- **`@description` and `@metadata` (C-46).** They follow MTK's `@mtkmodel`. The description goes into the inner System through `ConstructionBase.setproperties`, a new direct dependency that MTKBase already loads. Each `Key = value` metadata entry goes through `setmetadata`. `ModelingToolkitBase.description(sys)` is forwarded to the inner System, and that of a compiled model to its authored model. A metadata key that is not a type is an `ArgumentError` when the model is built.
- **Shows (C-78) and the W-lite inventory.** There are new 2-arg `show` methods for `PottsSystem`, `CompiledPottsSystem`, `PottsProblem`, `PottsIntegrator` and `CPMState`. Each prints one line under 200 characters with the lattice size. There are short 3-arg shows for the CorePotts types, and the `PottsSystem` 3-arg show is unchanged. The shows print only host-side facts held in the structs (sizes, cell-slot counts, names, the seed as stored): a count of live cells would read the volumes, a device-to-host copy on a GPU state. The W-lite owned-method inventory (`test/wlite_tests.jl`) was updated for the added API:
  - The new `Base.show(PottsSystem)` was added to the owned list. The count of owned methods outside `mtkcompile`, `extend` and LatticeFields goes from 34 to 35, and the scanned count goes from 27 to 28.
  - The refusal methods go from 49 to 58, because the plain `JumpProblem` refusal on a `PottsSystem` is now ten typed methods (above) instead of one.
- **A coupled PDESystem's variables index a solution (C-40).** `sol[c]` and `sol[c(t, x, y)]` with the PDESystem's own dependent variable (or its function) read the model's field `c`. Only the PDESystem's own variables map. A foreign variable that only shares the name (`c(t, y)`) is not the field, and an expression of it is refused as an unknown symbol, as before.

## D-294 Structural conformance, part 2: LinearSolve everywhere, time and tolerance types, public interface, discretization (2026-11-19; B6b under D-287)

- **Implicit field solves go through LinearSolve (C-63).** Two Krylov solves were still outside LinearSolve: the coupled tangent solve (`_tcoupled!`, FGMRES on the coupled operator) and the growth check of `coupled_growth`. Both now solve through a LinearSolve cache (`init(LinearProblem(A, b), LatticeGMRES())`, then `solve!`); `CoupledShift` is an `AbstractSciMLOperator`, and `LatticeBlockSolve` preconditions it through its operator. The device solvers (`LatticePCG`, `LatticeGMRES`, `LatticeMultigrid`) were already LinearSolve algorithms (D-290); a new GPU test checks that `solve(LinearProblem(...), alg)` on a device field's operator equals the fused field solver exactly, and the host LinearSolve result to `rtol = 1e-5`. The growth check builds its LinearSolve cache once per shift, size and budget and keeps it on the group (setting `A` again rebuilds the block preconditioner for the current operator); the tangent's swap of the right side is restored in a `finally`. No exception is needed.
- **Time and tolerance types (C-61).** `FieldProblem`, `FieldSolution` and `FieldIntegrator` take the time type `TT` from `tspan` (`float` of the promoted endpoints; an integer span becomes `Float64`), and so do the ODE problem and the PDE time domain. `sol.t`, `integ.t`, `saveat`, `tstops` and the window arithmetic keep `TT` (Float32 and BigFloat tested; BigFloat on the CPU only). The time tolerance of window ends is `_ttol` (`eps(TT)`-scaled) instead of `1e-9 * dt`; a count of save times rounds to the nearest whole number within the tolerance and floors otherwise (adding the tolerance overcounted once `4 eps ≥ 1`, from 2^21 in Float32). A Float32 span is also tested through `sol(t)`, `reinit!`, `add_tstop!` and `step!(integ, dt, true)`. Kept in `Float64` on purpose:
  - the runtime clock that group runtimes and kernels read (converted at the `advance!` boundary; a device has no `Float64`, and the kernels read the clock in the compute type);
  - the stored `reltol` of the field algorithms and `LatticeDiscretization.clock` (configuration values, converted where used);
  - `PottsProblem`'s `tspan`, which counts MCS (exception X2 of D-287).

  `SweepSpec` stores `float(offset)` and `float(mcs_duration)` (a `Float32` offset stays `Float32`); each must also be finite as a `Float64`, since the CPM clock is `Float64`. The fingerprint hashes both in `Float64`, and the cell and model ODE steps take `Float64(mcs_duration)`, so `0.5`, `1//2` and `0.5f0` build the same code and fingerprint; `0.1f0` hashes and clocks as `Float64(0.1f0)`, as before. A `Lifecycle`'s division normal is evaluated in the state's float type (`along_minor_axis` converts its `Float64` instance). Frozen-test edit (standing OK, logged here): `lib/PottsModels/test/acceptance/p6_0av_mcs_duration.jl` checked `=== Float64(v)`; both of its loops now check `isequal(…, float(v))` and the type `typeof(float(v))`, because the stored value now keeps the given float type. Nothing weaker is checked.
- **CorePotts' interface for model compilers is public (C-43).** The CorePotts names that Potts uses are declared `public` (`CorePotts.MODEL_COMPILER_INTERFACE`, 44 names), each with a docstring, and listed in the API page under "Interface for model compilers". The 16 that started with an underscore are renamed plainly, with no aliases: `run_phases`, `derived`, `snapshot`, `run_phase`, `sync!`, `adapt_host`, `host_leaves`, `host_buffer`, `bump!`, `atomic_add!`, `cv_write!`, `to_host`, `praw`, `table_values`; `_copy!` becomes `counted_copy!` (a plain `copy!` would shadow `Base.copy!` in CorePotts); `_host_lattice(stats, l)` becomes a method of the exported `host_lattice`, so it leaves the list. Earlier DECISIONS entries and research notes keep the old names as history. Decision and phase IDs are removed from the docstrings of the list. `jl_gc_safepoint` is replaced by `GC.safepoint()`. The QA allowlist of qualified non-public CorePotts names is gone.
- **`analytic` of a `PDESystem` is read as a property.** Potts and LatticePDE read `sys.analytic` and `sys.analytic_func` (`PDESystem`'s own `getproperty` returns the stored fields) instead of `getfield`, so no internal access remains. A `get_analytic` accessor is requested upstream (SciML/ModelingToolkit.jl#5420, missing from `SYS_PROPS`); the code switches to it once a release has it. This supersedes the earlier `analytic` upstream-gap note (D-287, D-293), and it is not an exception.
- **Upstream gaps (R11).** These non-public uses have no public form. Each stays, with a comment, until the upstream issue (for the user to file) is resolved:
  - Julia: `ccall(:jl_cpu_pause)` (spin-wait hint; no `Base` form) in `CorePotts/src/transfers.jl`; `ccall(:jl_generating_output)` (`Base.generating_output` is not public) in `LatticeFields/src/problems/group.jl`; Base internals `Base.inferencebarrier`, `Base.afoldl`, `Base.setindex` (tuple/NamedTuple), `Base.typename`, `Base.RefValue`, `Base.@nospecializeinfer`, `Base.dotview`, `Base.deepcopy_internal`, `Base.remove_linenums!`, `Base.@__doc__`. Upper bound `julia = "1.12 - 1.13"` on Potts, CorePotts and LatticeFields.
  - ModelingToolkitBase: `get_unit`, `ParameterIndex`, `VariableTimeDomain`, `IntegerSequence`, `get_poissonians`, `get_noise_eqs`, `description`. `ModelingToolkitBase = "1.77"` (the usual caret bound) on Potts and LatticePDE; the dependency-update batch that follows tests the newest releases.
  - Krylov.jl's vector-interface functions (`kdot`, `knorm`, `kaxpy!`, `kaxpby!`, `kcopy!`, `kdivcopy!`, `kfill!`) and workspace names (`FgmresWorkspace`, `KrylovConstructor`); `Krylov = "0.10"` is already bounded. (`CoupledVector`'s `AbstractVector` supertype is conforming, user ruling 2026-11-19, and is not listed.)
  - SciMLBase `CheckInitFailureError`; the SciMLStructures interface names; SymbolicUtils `FnType`; Symbolics `rename` and `VarDomainPairing`. These packages keep their existing major-version bounds.
- **`discretization` on `PottsProblem` (C-41).** `PottsProblem(…; discretization)` (also `remake` and `generated_code`) takes any `SciMLBase.AbstractDiscretization`:
  - Left out, or a `LatticeDiscretization` of the model's lattice: the fused lattice fields, unchanged (same code, same fingerprint). The given discretization is checked: its grid is the lattice's, its methods are `FiniteVolume`, and `T`, `backend`, `domain` and `clock` are left out or agree with what the problem sets; otherwise an `ArgumentError` names the route.
  - Any other discretization: one host phase after the fill phase steps `discretize(Potts.fields(model), d; inputs)` over each MCS window with `field_solver` (required, a SciML algorithm and not a lattice field solver, also when `remake` keeps the discretization), one integrator per trajectory, its `getu`/`setu`/`setp` accessors built once with it, nothing saved. Each window sets the inputs and parameters (`setp`), then the fields (`setu`), then calls `reinit!(integ, copy(integ.u); t0, tf)`, so every algorithm, including ones that copy the state at `reinit!`, starts the window (and its first step size) from them.
  - The contract: `discretize` takes `inputs = [name => array, …]`, and its integrator reads and writes each field by name as a vector of the lattice's sites in column-major order (`getu`, `setu`) and sets inputs and parameters by name (`setp`). `PottsProblem` and `remake` check it once (a discretizer without `inputs`, a missing field, input or parameter, a field length other than the lattice's site count, and a `discretize` that fails with its own error, e.g. one taking `kwargs...`) and throw an `ArgumentError` naming it, with the original message. A discretization that grids the domain its own way (MethodOfLines) does not meet it, so "any" means any that meets the contract. CPU only; refused with aux fields, map fields, a sub-MCS `repeat` of the fields, field entries in `solvers`, and `FieldGroups`. The fingerprint hashes the discretization and the algorithm. Solver keywords (`reltol`, …) of that solve are not exposed yet.
  - Tests: an explicit `LatticeDiscretization` run equals the default run; a reference finite-difference discretizer written in the tests (Tsit5) matches the lattice fields' mean and maximum by a paired TOST over 24 seeds (margins 1 % and 5 %), against the lattice fields stepped finely in time (`ExplicitEuler(substeps = 50)`). Against the default one Euler step per MCS the mean differs by 1.6 % (the default's time error) and the TOST fails, which also shows the test resolves such a difference. Further tests: a parameter written mid-run (`integ.ps[k] = v`) reaches the discretized fields; a matching `LatticeDiscretization` keeps the default's fingerprint and another discretization changes it; each refusal above, each contract violation (including a `kwargs...` discretizer that throws), and a device backend given to `PottsProblem` or `solve` throw an `ArgumentError`.

## D-295 Dependency update to the latest releases (2026-11-19; user ruling 2026-11-19)

- **Julia 1.13.3 → 1.13.4** on the PC (the juliaup release channel); every manifest records `julia_version = "1.13.4"`. The bound stays `julia = "1.12 - 1.13"`.
- **Versions, before → after, by environment** (direct dependencies; the workspace has one manifest, so a package has one version in every environment). Already the latest and unchanged: SciMLBase 3.58.0, LinearSolve 5.18.3, Krylov 0.10.12, SciMLStructures 1.10.6, SymbolicIndexingInterface 0.3.56, DomainSets 0.8.3, Makie 0.24.17, CairoMakie 0.15.17, OrdinaryDiffEqTsit5 2.1.5, OrdinaryDiffEqRosenbrock 2.7.5, OrdinaryDiffEqBDF 2.4.14, OrdinaryDiffEqSDIRK 2.9.8, DiffEqCallbacks 4.19.6, SimpleNonlinearSolve 2.14.6.
  - `.`: ConstructionBase 1.6.0 → 1.6.1; JumpProcesses 9.33.1 → 10.2.0; KernelAbstractions 0.9.45 → 0.9.48; ModelingToolkitBase 1.77.5 → 1.81.0; PrecompileTools 1.3.4 → 1.4.0; StaticArrays 1.9.24 → 1.9.25; SymbolicUtils 4.55.0 → 4.56.2; Symbolics 7.48.0 → 7.49.0; DynamicQuantities 1.13.0 → 1.14.0 (weak)
  - `test`: Aqua 0.8.18 → 0.8.19; DynamicQuantities 1.13.0 → 1.14.0; ForwardDiff 1.4.7 → 1.5.0; JET 0.13.1 → 0.13.3; StaticArrays 1.9.24 → 1.9.25
  - `docs`: Documenter 1.19.0 → 1.20.0; Literate 2.21.0 → 2.21.1
  - `benchmark`: KernelAbstractions 0.9.45 → 0.9.48; StaticArrays 1.9.24 → 1.9.25
  - `lib/CorePotts`: Adapt 4.7.4 → 4.8.0; KernelAbstractions 0.9.45 → 0.9.48; StaticArrays 1.9.24 → 1.9.25
  - `lib/CorePotts/test`: Aqua 0.8.18 → 0.8.19; ForwardDiff 1.4.7 → 1.5.0; JET 0.13.1 → 0.13.3; KernelAbstractions 0.9.45 → 0.9.48; StaticArrays 1.9.24 → 1.9.25
  - `lib/LatticeFields`: KernelAbstractions 0.9.45 → 0.9.48; ForwardDiff 1.4.7 → 1.5.0 (weak)
  - `lib/LatticeFields/test`: Aqua 0.8.18 → 0.8.19; ArrayLayouts 1.16.0 → 1.16.1; ForwardDiff 1.4.7 → 1.5.0; JET 0.13.1 → 0.13.3; KernelAbstractions 0.9.45 → 0.9.48
  - `lib/LatticePDE`: KernelAbstractions 0.9.45 → 0.9.48; ModelingToolkitBase 1.77.5 → 1.81.0; PrecompileTools 1.3.4 → 1.4.0; SymbolicUtils 4.55.0 → 4.56.2; Symbolics 7.48.0 → 7.49.0
  - `lib/LatticePDE/test`: Aqua 0.8.18 → 0.8.19; ForwardDiff 1.4.7 → 1.5.0; JET 0.13.1 → 0.13.3; KernelAbstractions 0.9.45 → 0.9.48; ModelingToolkitBase 1.77.5 → 1.81.0; SymbolicUtils 4.55.0 → 4.56.2; Symbolics 7.48.0 → 7.49.0
  - `lib/MakiePotts`: PrecompileTools 1.3.4 → 1.4.0
  - `lib/MakiePotts/benchmark`: no direct dependency moved
  - `lib/MakiePotts/docs`: Documenter 1.19.0 → 1.20.0; ModelingToolkitBase 1.77.5 → 1.81.0
  - `lib/MakiePotts/examples`: no direct dependency moved
  - `lib/MakiePotts/test`: Aqua 0.8.18 → 0.8.19; JET 0.13.1 → 0.13.3
  - `lib/PottsModels`: PrecompileTools 1.3.4 → 1.4.0
  - `lib/PottsModels/test`: Aqua 0.8.18 → 0.8.19; JET 0.13.1 → 0.13.3
  - `.github/ci/runic` (its own manifest): Runic 1.10.0 → 1.13.0.
  - Indirect updates: Adapt 4.8.0, BlockArrays 1.11.0, DataStructures 0.19.7, DiffRules 1.18.0, DifferentiationInterface 0.7.22, EnzymeCore 0.8.28, FillArrays 1.19.0, LogExpFunctions 1.0.6, MutableArithmetics 1.9.5, PrettyTables 3.5.1, SpecialFunctions 2.9.2, StaticArraysCore 1.4.5, TimerOutputs 1.2.3.
  - `lib/MakiePotts/{benchmark,docs,examples,test/backends}` are outside the workspace and have no manifest; their compat names unregistered internal versions that no longer exist (Potts "0.3", MakiePotts "0.3", CorePotts "0.2"; the packages are at 0.4, 0.4 and 0.3), so they do not resolve on their own. This predates the update and is a follow-up. The versions above are the workspace's.
- **Compat changes.** `JumpProcesses = "9.33"` → `"10.2"` (root); `ModelingToolkitBase = "1.77"` → `"1.81"` (root and LatticePDE; 1.78 and later need JumpProcesses 10). No other bound moved: every other newest release is inside its existing bound, or blocked below.
- **Blocked updates** (each stays at the newest version that resolves):
  - KernelAbstractions 0.10.x: JumpProcesses 10.2.0 has weak compat `KernelAbstractions = "0.9.36 - 0.9"` (its main branch too), and LinearSolve 5.18.3 has `KernelAbstractions = "0.9.30 - 0.9"`. Stays at 0.9.48. KA 0.10 is also a breaking release for us: its CPU backend runs on PoCL (OpenCL), and the CPU checkerboard launches its threaded phases through the KA CPU backend, so the port moves those phases to the host executor, with an A/B. Four test fixtures subtype `KernelAbstractions.GPU`, which 0.10 renames `Backend` (`lib/CorePotts/test/shared/cell_sums.jl`, `lib/LatticePDE/test/shared/numbers.jl`, `test/fields_testsetup.jl`, `test/fields_discretization_tests.jl`). Follow-up once JumpProcesses and LinearSolve allow 0.10.
  - AMDGPU 2.9 to 2.12 (stays 2.8.0): 2.9 and 2.10 have weak compat `KernelAbstractions = "0.10"`, and 2.11 and later have it as a strong dependency at `"0.10"`. The resolver rejects 2.9.0 and 2.11.0 because LatticePDE bounds KA to 0.9.42 - 0.9 (`~/lpwork/deps-update/probe/resolve.log`). AMDGPU 2.9 and later no longer depend on ROCmDeviceLibs_jll.
  - Metal 1.11 and 1.12 (stays 1.10.3): the resolver rejects 1.12.0 because KA 0.9 caps Metal at 1.11.1. For Metal 1.11.0, its `LLVMDowngrader_jll = "0.10"` leaves only GPUCompiler 2.7.0. For Metal 1.11.1, its GPUCompiler floor of 2.8.1 and the LLVM bounds (Metal, AllocCheck) leave GPUCompiler 2.8.1 to 2.10.0. Each of those GPUCompiler versions needs AMDGPU_LLVM_Backend_jll 23.1.1 to 23.1.3, and AMDGPU 2.8 needs 22.1.8 (`~/lpwork/deps-update/probe/resolve.log`).
  - AllocCheck 0.2.8 (stays 0.2.7): needs LLVM 10; AMDGPU 2.8 allows LLVM 9.0 to 9.13.2.
  - Atomix 1.7 (stays 1.2.1): needs UnsafeAtomics 0.4; AMDGPU 2.8 allows 0.3.0 to 0.3.4.
  - DynamicPolynomials 0.7 (LatticeFields test; stays 0.6): Symbolics 7.49.0 has compat `DynamicPolynomials = "0.5 - 0.6"` (0.7 needs MultivariatePolynomials 0.6, Symbolics needs 0.5).
  - Combinatorics 1.1 (stays 1.0.2): SymbolicUtils 4.56.2 allows 1.0.0 to 1.0.2.
  - OrdinaryDiffEqCore 5.0.0 (stays 4.x): every OrdinaryDiffEq solver package (Tsit5 2.1.5, Rosenbrock 2.7.5, BDF, SDIRK, OrdinaryDiffEq 7.8.1) allows Core 4 only. The LatticeFields weak bound `"4"` stays.
- **Breakage fixed.** No deprecation warnings from our code (LatticePDE, LatticeFields, CorePotts and Potts suites run with `--depwarn=yes`). Two Potts test failures:
  - The field a condition sets was the first field read in a walk of the condition's left side. With SymbolicUtils 4.56.2 and Symbolics 7.49.0 the product `(1 + u(t, 0, y)) * c(t, 0, y)` walks `u` first (the old dependencies pass under Julia 1.13.4), so a Robin coefficient that reads `u` named `u` as the set field and the refusal named the wrong check. The set field is now the field that a term reads as its own (`c(t, 0, y)`, `Differential(x)(c(t, 0, y))`, a bare `c`, or one of these as a factor), so it no longer depends on factor order.
  - `SimpleBroyden` in the `initializealg` test reached the negative root of `p[1]^2 ~ volume` from the guess 1. It starts from an identity Jacobian, so the root it reaches is not set by the guess. With the old dependencies, Julia 1.13.3 gives +4 and Julia 1.13.4 gives -4, the same as the new dependencies; `p_2` is -4 in all three runs (`~/lpwork/deps-update/probe/broyden2.log`). The test now checks the guess's root with `SimpleNewtonRaphson`, and checks that Broyden solves the equations (`p_1 .^ 2 ≈ volume`).
- **ROCmDeviceLibs_jll: integer powers as product chains; held at 6.2.1 for `log1p`** (user ruling 2026-11-19). ROCmDeviceLibs_jll moved 6.2.1 → 7.0.2, an indirect update through AMDGPU 2.8.0. The first gate's device IR scan found `double` in 12 Potts cell-phase kernels.
  - Cause. Base's `literal_pow` expands only exponents -2 to 3 into products. Any other integer exponent calls `^(Float32, Int)`, which AMDGPU 2.8 overrides on the device with ocml `pow_f32`. In device libraries 7.0.2, `pow_f32` widens its argument to double and takes `llvm.frexp.f64`.
  - Fix. One helper, `LatticeFields.Compile.powi(x, n)`, computes `x^n` by squaring and multiplying, with one reciprocal for `n < 0`. Potts' lowering calls it for every constant integer exponent, an integer-valued float such as `2.0` included. A negative power of an integer base takes the model's float type first (Symbolics usually rewrites `x^-3` as `(1/x)^3`, which is already a float). Field kernels call it for every integer power that the product-chain pass leaves (above 4 and below 0, and all of them in the debug mode). No library `pow` is called for these on any backend. Results change by a few ulp: Base's `Float32 ^ Int` computes in Float64, and the product chain has a relative error up to about `(|n| - 1) * eps`.
  - Hold. With the fix and 7.0.2, the GPU group still finds `double` in 6 cell-phase kernels (`~/lpwork/deps-update/gate3/GPU.log`). They come from the two `log1p` models of the ODE-expansion acceptance test (`lib/PottsModels/test/acceptance/p6_0ag_ode_expand_all.jl`): `P60agIf5`, a cell ODE `D(y) ~ ifelse(y > 0.1, 0.01volume - log1p(y), …)`, and `P60agModelIf5`, the same form as a model ODE in `g`; three kernels each. Ocml `log1p_f32` also widens to Float64 in 7.0.2. A ROCm probe on the branch shows one kernel with `double` each for `log1p(y)` and `z^2.5`, and none for `z^4`, `y^4`, `log(1 + y)` or `exp` (`~/lpwork/deps-update/probe/gpuir-head-7.0.2.log`). The scan stays strict, so the test environment holds `ROCmDeviceLibs_jll = "~6.2.1"` until the KernelAbstractions 0.10 / AMDGPU 2.9+ port, which drops ROCmDeviceLibs_jll. Users on AMDGPU 2.8 resolve 7.0.2: their Float32 kernels with `log1p` or a float or parameter exponent hold a few Float64 operations (slower on RDNA, results still correct).
  - 6.4.1. AMDGPU 2.8.0 allows ROCmDeviceLibs_jll 5.6.1 to 6.2.1 and 7.0.2 only, so 6.4.1 cannot resolve (`~/lpwork/deps-update/probe/pow-devicelibs.log`, note at the end), and `"~6.2.1"` selects 6.2.1.
  - Gates on 7.0.2. Potts lowering fixed only (`gate2`): CorePotts scan `with_double = 0`, Potts full scan 6 kernels with `double` (the `log1p` ones); every other lane passed. With the field path also fixed (`gate3`): the same, every other lane passed. With the hold (6.2.1), the GPU group passes: CorePotts scan `with_double = 0`, coverage 55 of 55 (`~/lpwork/deps-update/gate3-gpu/GPU.log`).
- **Docs: an unresolved `@ref`.** `ParameterTangent`'s docstring, public since D-294, linked to `tangent_run`, which has no docs entry, and the docs build failed on it (CI on the D-294 merge). `tangent_run` stays internal, and the docstring names it in plain backticks. A static check of every `@ref` in the public docstrings of the documented modules and in the pages under `docs/` (`~/lpwork/deps-update/probe/refcheck.jl`, outside the repository) finds no other unresolved target. On the old tree it flags `tangent_run` (control).
- **Adoptions.** None of substance: the releases read (JumpProcesses 10, ModelingToolkitBase 1.78 to 1.81, SymbolicUtils 4.56, Symbolics 7.49, LinearSolve 5.18, AMDGPU 2.9 to 2.12, Metal 1.11 and 1.12, KernelAbstractions 0.10, Runic 1.11 to 1.13) add no public API that removes a workaround here. JumpProcesses 10 moves `rng` to `solve`; Potts only refuses `JumpProblem`s, so nothing changes. `get_analytic` is still absent from ModelingToolkitBase 1.81 (SciML/ModelingToolkit.jl#5420 is open), so `sys.analytic` stays.
- **Upstream gaps, corrected.** `Base.ispublic` shows no name changed status between the old and new versions, but six names listed in D-294 were already public at both: ModelingToolkitBase `get_poissonians` and `get_noise_eqs` (`@public` through `SYS_PROPS`), SymbolicUtils `FnType`, the SciMLStructures interface names, Krylov `FgmresWorkspace` and `KrylovConstructor` (exported), and `Base.remove_linenums!`. They leave the QA allowlists. The list now reads:
  - Julia: `ccall(:jl_cpu_pause)`, `ccall(:jl_generating_output)`, `Base.inferencebarrier`, `Base.afoldl`, `Base.setindex`, `Base.typename`, `Base.RefValue`, `Base.@nospecializeinfer`, `Base.dotview`, `Base.deepcopy_internal`, `Base.@__doc__`.
  - ModelingToolkitBase: `get_unit`, `ParameterIndex`, `VariableTimeDomain`, `IntegerSequence`, `description`. Bound `"1.81"`.
  - Krylov.jl's vector-interface functions `kdot`, `knorm`, `kaxpy!`, `kaxpby!`, `kcopy!`, `kdivcopy!`, `kfill!`.
  - SciMLBase `CheckInitFailureError`; Symbolics `rename` and `VarDomainPairing`.
- **Possible performance effects** (for the A/B): Julia 1.13.4 (everything); StaticArrays 1.9.25 and KernelAbstractions 0.9.48 (kernels and the CPM runtime; 0.9.46 to 0.9.48 are backports); Adapt 4.8 (device argument conversion); ForwardDiff 1.5 (the LatticeFields Jacobian extension); Symbolics, SymbolicUtils and ModelingToolkitBase (compile and code-generation time: `mtkcompile`, the first MCS). The GPU stack (AMDGPU 2.8.0, Metal 1.10.3) is unchanged.

## D-296 PottsModels tests on ReTestItems, with plain file names (2026-11-20)

- **Port.** Every file under `lib/PottsModels/test` is a ReTestItems file, as in the Potts suite: one `@testsetup module …Setup` holds the file's definitions, and each top-level testset is a `@testitem` that declares the setup. `runtests.jl` calls `ReTestItems.runtests` on the files of the selected groups. The old module runner is deleted. It evaluated each file in its own module, loaded every earlier file "definitions only" and rewrote `Main` to the file's module. The test project gains `ReTestItems = "1.35"`.
  - Shared code. A setup cannot use another setup, so code that several files share is a plain file under `test/shared/` that each setup includes: `common.jl` (the names every setup starts from), `export_visible.jl` (the last line of every setup: export every visible name, so an item sees what the file's top level had), and the helpers of the reproduction families (`merks.jl`, `foam.jl`, `openvt_sweeps.jl`) and of several acceptance files (`selfcheck.jl`, `split_cells.jl`, `salted_hashes.jl`).
  - Definitions in `Main`. Two files compare the canonical strings or fingerprints of a model with those of a fresh `julia` process (`canonical_solver_strings_tests.jl`, `sweep_validation_tests.jl`). A fingerprint prints a function or type with its module, and a setup module's name is generated (`var"##…"`), so these files define their models in `Main` once per process through `shared/main_definitions.jl` (`define_in_main`) and bind them in the setup. The fresh process evaluates the same source string at its top level. `define_in_main` refuses a name that `Main` already defines, so two files cannot share a `Main` definition silently (the two files name their helpers `solver_string_sigma` and `sweep_sigma`).
  - Root suite. The Potts GPU acceptance items and `transfer_counts_tests.jl` ran PottsModels files by `include`. They now go through `test/shared/pottsmodels_test_file.jl`, which evaluates a file's setups in a module and runs each item as `ReTestItems.runtests` would, without registering the file's items. The Metal paths (`transfer_counts_tests.jl`, the Metal branch of the GPU items) are not run on this machine.
- **Names.** Files are `<topic>_tests.jl`, with the topic in plain words (`p6_0as_sweep_validation.jl` → `acceptance/sweep_validation_tests.jl`). Reproduction files keep the published-model number (`01_`, `04_`, `09_`, `10_`, `15_`); the two files named after decisions get topics (`15_openvt_d211.jl` → `15_openvt_manuscript_draft_tests.jl`, `15_openvt_d213.jl` → `15_openvt_package_delivery_tests.jl`). The setup is `<Topic>Setup`, and item titles start with the topic. The identifier prefixes (`P60AS_`, `p64r_` and the like, about 2700 names) are gone: names are plain, and a clash after stripping got a word (for example `GlobalVeto…` → `GlobalConnectivityVeto…`, `eval` → `evaluate_at`). Titles and comments carry no roadmap item, review or plan IDs; `D-nnn` stays in comments only. The prose about the deleted frozen-test mechanism is removed. The full map, old file → new file → setup, is in the commits of this change (120 files, `git log --follow`).
  - Kept on purpose: strings that committed data or a document record (the `item` fields of the provenance records, the page item IDs and the `## FULL record (…)` markers that the runners write, and the path `lib/PottsModels/test/reproductions/15_openvt_d211.jl` that the manuscript-draft record names as its test file at the record's commit); published validation-row IDs (`V-E1`, `O1`, `R1`, `M1`, the manuscript's `G1`, figure numbers). The runner scripts under `reproductions/data` are unchanged (they run at their record's commit). Also kept: the README text that `openvt_submission_package` writes (it names `15_openvt_package.jl`, as in the published package), the `test/papers.jl` label of a 09 verdict row (as in its committed `verdicts.tsv`), and the row IDs that the transfer-counter test looks for in the host-transfer audit document.
- **Sharding.** `GROUP=PottsModels POTTSMODELS_SHARD="k/3"` still selects shard k of 3: `runtests.jl` sorts the group's files by `shard_weights.toml` (seconds per file, the new paths, measured on the PC with 4 threads) and assigns each, longest first, to the lightest shard; a file with no weight gets the median. `test_groups.toml` now names each group's files (`dirs`, `files`, `exclude_files`). Shard times on the PC (3 shards in parallel, 4 threads each): 1189, 1161 and 1143 s, measured with the old weights, which named no new path, so every file took the median weight. The new weights come from that run (per-file time from the item start times), and the split they give is 1156, 1157 and 1156 s. gate-parallel.sh and the workflows are unchanged.
- **Counts.** Pass + Broken per file match the old suite (compared on the PC, 2026-11-20), except in six files where the old runner counted testsets twice. Before a file ran, the old runner loaded each earlier file of its shard that was not yet loaded, "definitions only". That load dropped only top-level `@testset`s, so the `if !FULL` SMOKE testsets of those earlier files ran once more, counted under the first later file of the same shard. The extra counts match the SMOKE testsets of the earlier files in the old shard composition: `04_foam_kb_scan` +24 (`04_foam` 19 + 5; 274 → 250), checkerboard +29 (`04_foam_kb_scan` 5, `10_akeeb` 15, calibration 9; 1555 → 1526), `f1_f4` +10 (`d211`; 152 → 142), `f5` +47 (checkerboard page 1, `d211` 10, `f3_f8` 36; 121 → 74), `d211` +54 (24 + 5 + 15 + 9 + 1; 956 → 902), `15_openvt_page` +24 (`f5`; 385 → 361). `01_merks_page` gains nothing, because the `01_merks` and `01_merks_2008_figures` SMOKE testsets are not inside `if`. Total Pass + Broken: 40 753 before, 40 565 after; the difference, 188, is the sum of the six. Both count runs left `OPENVT_PACKAGE_BULK` unset, so for `15_openvt_package_tests.jl` (351) and `15_openvt_package_delivery_tests.jl` (42) they compare only the no-bulk path: Fail + Error is 393 in both runs, all in these two files. The gate sets `OPENVT_PACKAGE_BULK` to `~/potts-ci/openvt-bulk`, and both files pass there.
- **Frozen edits** (standing OK): the tests moved and were renamed, and identifiers were renamed; no assertion, tolerance or seed changed. Order-dependent tests are self-contained: each item reads only its setup.

## D-297 No development-process IDs outside the design docs, and a guard that keeps them out (2026-11-20; user rulings of 2026-11-16 in `research/conformance/phase-names.md`, and of 2026-11-20 on the status page and the process pointers)

- **Scope.** Part 2 of the phase-names batch (part 1 is D-296): the package sources, extensions, the root, package and benchmark tests, the reproduction pages, the docs pages, the status page, READMEs, CONTRIBUTING, CI files and tools. Roadmap items, field-compiler and test-suite items, milestones, review rounds and findings, design studies (`P3-mg`, `P4-mg42`, `P3-rev`), design-draft sections, superseded design labels ("W-lite", "front end A/B", "v3 §") and phase-scoped decision IDs (`D-F2-1`, `D-C8`) are replaced by what they name. Error messages that cited a roadmap item now say "not supported yet". The prose about the deleted frozen-test mechanism is removed.
- **Decision IDs.** Plain `D-nnn` stays only in code comments, as a rationale link. It is removed from error messages, docstrings, docs pages and the reproduction pages (their prose and the "Reason" column of their changelogs); where the reason matters it is stated in words ("pre-registration", "the paper, not the authors' code, is the target"). Two page tests changed with the text they read: the 01 page test looks for "The paper is the target" instead of `D-200`, and the 15 checkerboard page test no longer requires `D-008` and `D-220` among the causes it finds on the page.
- **Process pointers.** Comments that pointed at AUTONOMY sections (`benchmark/README.md`, `benchmark/ab.jl`, `benchmark/test/lock_and_gpu_timing.jl`, `tools/exclusive.sh`, two PottsModels acceptance files) state the rule in words instead.
- **Status page.** `docs/status/render.jl` lists the remaining work by plain topic name, each with a state (done, open or planned) kept by hand next to it; it no longer reads `ROADMAP.md` or shows a roadmap ID. The model notes in `docs/status/models.toml` name the remaining work in words.
- **Renames.** Test and benchmark files get topic names (`wlite_tests.jl` → `system_container_tests.jl`, `fields_couple_b6_tests.jl` → `fields_couple_checks_tests.jl`, `k3_chain.jl` → `chain_relaxation.jl`, `k4_monolayer.jl` → `monolayer_cases.jl`, `x1_exact_tests.jl` → `bit_exact_kernels_tests.jl`, and the others in the commits), with every reference followed (runners, `test_groups.toml` tags, CI, docs). Internal test identifiers lose their codes and get spelled-out names (`p60vx_` → `transfer_`, `K4_` → `MONOLAYER_`, module `B6` → `Check`, `W2` → `Input`, `P60ccDevice` → `TestDevice`, `WLite…`, `p69_`, and the others in the commits). No public package-source identifier was renamed. Tolerances and seeds are unchanged; apart from the two page tests above, assertions changed only by renames. The reproduction 01 page marker is `## FULL record: begin` / `end`, renamed with its page test.
- **Benchmark output.** `benchmark/kinetics/monolayer_cases.jl` took its output directory from argument 4 with a default under a personal scratch directory. The default is now `monolayer_cases` under the current directory (made absolute), documented in the script header; the argument is unchanged.
- **Guard.** `qa_phase_tokens(text)`, `qa_decision_ids(line; prose)` and `qa_no_phase_names(root; allow)` in `test/shared/qa_common.jl`, run once in the Potts QA item "no development-process IDs in names, titles, comments or messages". It is a hard `@test`.
  - **Process IDs.** The pattern matches ID shapes only, never prose words: roadmap items, including CamelCase item names (`P60ccDevice`), review labels ("review M2", "review 4", "review B1", "(B1)"), design studies (`P3-mg`, `P3-rev`, `P3-mtk`, `P3-wlite`, `P4-mg`) and the other shapes listed in the file. Domain names of similar shape (`F1-F4`, `V-C12`, `O5`, `RK4`, `BDF2`, `T1`, `Step 1:`, `p53`) do not match. "round" and a number is not matched on purpose: domain text uses it ("50 Eden rounds").
  - **Decision IDs.** `D-` and three digits is flagged in every line of a prose file (a file not ending in `.jl`, `.sh`, `.toml`, `.yml`, `.yaml` or `.py`, and the Literate reproduction and model pages) and, in a code file, only before the first `#` of the line. The heuristic misses a decision ID that follows a `#` inside a string or docstring line.
  - **Controls.** Positive, negative and scratch-directory controls cover each pattern.
  - **Scope.** Tracked files (`git ls-files`, or a directory walk without git) under `src`, `ext`, `lib/*/src`, `lib/*/ext`, `test`, `lib/*/test`, `benchmark`, `docs/src`, `docs/models`, `docs/status`, `docs/make.jl`, `lib/*/reproductions/*.jl`, `tools`, `.github`, and the READMEs and CONTRIBUTING files, in contents and paths; it reports `file:line: token`. It skips `docs/design/`, `CLAUDE.md`, `.claude/`, the committed records under `lib/PottsModels/reproductions/data/` and its own allowlist.
- **Allowlist** (`test/phase_names_allow.txt`, `path<TAB>token<TAB>reason`). Every entry is a string fixed by committed data or a design document:
  - the `item` values of the reproduction records' `provenance.toml` (`openvt_submission_package` finds its records by them, and the PottsModels tests compare them);
  - the `P615M_`/`P615F_` names that the committed checkerboard run scripts define and the kinetics benchmarks include;
  - the row IDs that the transfer-counter test looks for in the host-transfer audit document;
  - decision IDs that page tests read from or write in the committed record formats: the `decision` field of the 01 amendment record and of the 04 scan record, the 15 manuscript draft's `decisions` provenance list, and the cause strings fed to the 15 checkerboard cause parser.
  Renaming any of them means changing committed records, which ruling 3 forbids.
- **Kept, outside the guard.** `docs/paper_runs/`, the records under `reproductions/data`, and the design docs.
- **Open.** The coupled-PDESystem test setups keep short family prefixes (`Ce…`, `Cp…`, `Cr…`, `cp_`, `fs_`) that are abbreviations but not process IDs.

## D-298 QA guards: extension piracy, JET, check-bounds lanes, shared interface checks, export clashes, compat, a macro round trip, a CorePotts workload (2026-11-20)

Each guard is a test with a negative control, a planted defect it must fail on; the helpers and their docstrings are in `test/shared/qa_common.jl`. Times are item times in the full gate on the PC (Julia 1.13.4).

- **Extension piracy.** Aqua's piracy hunt inside each loaded extension of Potts, CorePotts, LatticeFields and PottsModels, with the parent's names treated as the extension's own. Control: a scratch parent and extension. Under 1 s.
- **JET.** `JET.report_package` in typo mode per package (undefined names and fields). Known reports are listed as `pattern => reason`: `broken` for reports that stay a `@test_broken` (LatticeFields: two `init` fields on a branch JET cannot rule out), `locals` for local-variable reports checked one by one and found correct. An unlisted report fails. Control: a scratch module analysed with `JET.report_file`, in its own item (5 s). Times in the full gate: Potts 177 s with the control in the same item (75 s without it, in a lighter run), PottsModels 116 s, LatticePDE 50 s, LatticeFields 46 s, CorePotts 33 s, MakiePotts 15 s. All stay in the default suite. `@test_opt` covers the walk of `LatticeRHS` (10 s).
  - The listed locals: values assigned and read under the same condition (CorePotts `members` and `cl` in `lifecycle.jl`, LatticePDE `dop` in `discretize.jl`), and variables a closure captures through a `Core.Box`, each read after its assignment. The boxed captures are performance leads, not fixed here: Potts `phases` and `lifecycle` (`problem.jl`, the build closure), LatticeFields `kb` and `b` (`solvers/kernels.jl`, the PCG and tangent kernel builders), LatticePDE `env` and `dompred` (`discretize.jl`) and `diff` (`operator.jl`), and the parameter `γ` in the constructor that `@potts_model` generates for the OpenVT reference model (the `&&` of an update lowers to a closure). All run at build time, not per MCS. A further lead: `_masked_rates!` dispatches at run time on every right-side call with masked fields.
  - Behavior fix found by JET: `LatticeFields.Problems` used `isfatal` without importing it, so when the implicit count of the report's route line failed, the report threw an `UndefVarError` instead of leaving the line out. A regression test covers it.
- **Check-bounds lanes.** CorePotts runs under `--check-bounds=yes` in push CI (262 s), after LatticeFields. Potts under the flag (1557 s with 4 workers) runs in `check-bounds-weekly.yml`, weekly and by hand, on the PC runner with its checkout on `monorepo`. Scheduled workflows fire only from the default branch, so the weekly run starts once the file reaches `main`. Control: an item per suite; with `POTTS_CHECK_BOUNDS_LANE=true` the flag must be on and a read past the end under `@inbounds` must throw. gate-parallel.sh is unchanged.
- **Interface checks.** The MTK system-interface walker and the SciMLBase problem, integrator and solution checks are shared helpers: the SciMLBase check runs for Potts, CorePotts, LatticeFields and LatticePDE, the MTK walker for Potts (the one package with its own system type). Controls: a system type and an integrator that lack the methods. `qa_failures` runs a control in a capturing test set through the public `@testset` route (Julia 1.12 and 1.13). About 25 s in Potts, a few seconds elsewhere.
- **Export clashes.** Names exported by two modules, one of them ours, bound to different objects. Checked across our six packages and Makie, Symbolics, ModelingToolkitBase, SciMLBase, DiffEqBase and the OrdinaryDiffEq solver packages in the workspace (the full ModelingToolkit and OrdinaryDiffEq are not in it). No clash. Control: two scratch modules. Under 1 s.
- **Ambiguities.** `getindex(::LatticeSolution, sym)` took any `sym` and was ambiguous with BlockArrays' and BandedMatrices' index types (6 ambiguities). `sym` is now a `Symbol`, `AbstractString` or `Number` (which covers `Num`), and the extension `LatticeFieldsSymbolicUtilsExt` adds `BasicSymbolic`; arrays and tuples of keys go to SciMLBase as before. Both packages join the LatticeFields ambiguity guard, with a control (a scratch array type whose `getindex` takes any key).
- **Persistent tasks.** Aqua's `persistent_tasks` is on again in CorePotts and MakiePotts; both pass.
- **Compat.** Every external test dependency has a `[compat]` bound, and a guard checks the test projects (control: a scratch project). `compathelper.yml` runs CompatHelper weekly and by hand on a GitHub-hosted runner, opens pull requests against `monorepo` only, and does not bump versions. Its schedule starts once the file is on `main`, and opening pull requests needs the repository setting that allows GitHub Actions to create them. The current LTS is 1.10 (1.10.13, 2026-11-20), so the D-281 exception stands.
- **Macro round trip.** Seven models that together use each `@potts_model` section are rebuilt from their payload by `PottsSystem(; name, <payload fields>...)` and must give the same fingerprint and the same state at every save. Controls: a dropped payload field and another seed. It does not show that each section can be written by hand with public constructors (a follow-up), and the `@description` and `@metadata` system metadata is not in the payload. 35 s.
- **CorePotts workload.** A hand-written two-cell `CPMFunction`, 2 MCS with `SequentialCPM`. A user's first hand-written run in a fresh process: 4.1 s before, 0.36 s after; `using CorePotts` 0.98 s before, 1.00 s after.
- **Coordinates in site updates.** `@after_mcs h ~ x` is refused today with a `PottsCompileError` that names `x`; the test is a `@test_broken` against the site-center oracle. The lowering is not in this change.

## D-299 Style: Runic on every file, 92 columns, runtime closures and `@inbounds` (2026-11-20; ruling R2 of D-287)

The last batch of the conformance series, one commit per package per change.

- **Fixed per R2.** Runic formatting of every Julia file, the 92-column limit, and closures on runtime paths.
- **Kept per R2.** Single-underscore private names, multi-letter type parameters, and closures on the compiler side (build time, lowering, `Expr` building).
- **Edits that change no behavior.**
  - Lowercase constants become uppercase constants, imports (`t_nounits as t`) or constructors (CorePotts division-plane normals).
  - Chained and multi-line ternaries become `if`/`elseif`, a helper or dispatch: 493 by script, 130 by hand, about 186 more where wrapping split a ternary.
  - Short-form definitions over several lines become long form: 1147, and 245 more from wrapping.
  - `===` on types becomes `<:` where a subtype test is meant (46 sites); about 23 identity tests stay.
  - Imports move to the module headers; no file mixes `import` and `using` blocks.
  - Splats of runtime collections become plain calls or loops. Splats into varargs builders (`arith!` in the LatticePDE lowering) and inside `Expr` building stay; both are build time.
- **Hot-path edits** (the A/B judges these).
  - Closures created per call: CorePotts, 8 functors and 1 `foreach` that becomes a loop (`_cv_writes!`); LatticeFields, 6 per-step closures become loops and 1 a functor.
  - `@inbounds`: every kept use (about 696) has an adjacent comment that states the bound. 4 uses are dropped, all cold scalar reads: `NonFiniteStop` (`r[end]`) in the Krylov stop, and `x.host[1]`, `rn[1]` and `rn[end]` in `coupled.jl`. `_csc_add!` now checks that the entry is in the column's pattern before its `@inbounds` update.
  - A/B result (d8e9c45f against 23d10fae, paired, controls): CPU pass, every case within 0.6 % (worst 1.0056, margin 1.0349); ROCm pass, every case within 0.2 % (worst 1.0020, margin 1.0039, a noisy merks2008 control). No measurable change.
- **Format check.** CI job "Runic formatting check": `Runic --check --diff` on every tracked `.jl` file except `lib/PottsModels/reproductions/data/` and `docs/references/`. The full clone (`fetch-depth: 0`) is gone. String literals are unchanged by formatting.
- **Fingerprints.** Unchanged between the batch base and its head, so earlier checkpoints stay valid. Compared: `prob.f.fingerprint` of the 12 reference models of the fingerprint property test (the PottsModels models and the division fixture), the hashes of every LatticeFields kernel compiled for them, and, for two LatticePDE systems (one field and two fields, Float32 and Float64, explicit steps; the one-field system also with BackwardEuler and CrankNicolson), the LatticeFields `fingerprint_text` and kernel hashes.
- **Line length.** At most 92 columns (`textwidth`). Wrapping keeps the parsed code (strings keep their value through `*` chains and `\` continuations) and the Literate `#hide` markers.
  - **Check.** `qa_long_lines` and `qa_line_allowlist` (`test/shared/qa_common.jl`), in the Potts QA item "lines fit in 92 columns", over the tracked `.jl` files minus `docs/design/`, `docs/references/` and `lib/PottsModels/reproductions/data/`. Negative controls: planted long lines, code that builds a table row, long code holding a short regex, a stale allowlist entry and an entry without a reason all fail.
  - **Counts.** Long lines in scope: 29,017 before, 818 after. Of the 818: 566 exempt by kind, 236 in the two whole-file entries, 16 matched by line entries.
  - **Exempt by kind** (566): a Markdown table row in a comment or docstring (403), a comment with a URL (26), raw HTML (31) or a Markdown heading (4) in a comment, a line made long by a URL, regex or raw string literal (the rest fits in 46 columns; 49), and a line inside a raw triple-quoted string (53). Code that builds a table row is not exempt.
  - **Allowlist** (`test/line_length_allow.txt`, 18 entries, each with a reason): 16 line entries (a recorded timing table, two aligned worked tables, a repository path, a CSV row of expected output) and 2 whole-file entries, the pages `01_merks.jl` and `15_openvt_monolayer.jl`, whose page tests read them as text.
  - **Follow-up.** Make the 01 and 15 page tests parse the tables instead of matching source text, then wrap the pages and replace the two `*` entries with per-block entries.
- **Test data.** `test/privileged_allow.txt`: the entry for the example `act[target] ~ …` in a `src/compile.jl` error message names the string chunk that holds it after wrapping. No assertion changed.

## D-300 Frame writer: states written to disk while the run continues (2026-11-20)

- **API** (CorePotts). `FrameWritingCallback(writer; saveat, save_everystep, save_start, save_end, save_idxs)` is an ordinary `DiscreteCallback` with `save_positions = (false, false)`; it does not change what the solution saves (R6). Writers subtype `AbstractFrameWriter` and add `open_frames!(w, u)`, `write_frame!(w, t, u)` and `close(w)`; a readable source adds `frame_times` and `read_frame`. `FrameFile(path; checkpoint = 10)` is the built-in writer: a directory of JLD2 segment files. `PottsFrames(path_or_source; prob)` reads lazily: `frames[i]`, `frames(t)`, `frames.t`, `frames.u`, iteration. MakiePotts `record_potts` and `explore_potts` read and render a `PottsFrames` one frame at a time; `renderframes` stays eager.
- **Design.**
  - Two reused host buffers (double buffering). On ROCm they are pinned through `KernelAbstractions.pagelock!` (documented KA API) in the extension, next to the unpin (`AMDGPU.Mem.unpin`); core has `_pin!`/`_unpin!` hooks that do nothing on other backends. The copy is `copyto!(…; async = true)` on the task's stream, and a `HIPEvent` recorded after it is the token that the writer waits on. AMDGPU has no public API for events or unpin, so `HIP.HIPEvent`, `HIP.isdone` and `Mem.unpin` stay in the extension with a comment. On the CPU the leaves are copied into the buffers with `copyto!`. No device code is added.
  - The run's device queue is waited for (`_device_wait`, on the run's task, since the stream is task-local) before the buffers are unpinned, on every path that can have a copy in flight: normal finish, writer error and interrupt. A failed `open_frames!` unpins without a wait, since no copy has been started.
  - A writer task (`Threads.@spawn`) takes `(buffer, t, token)` from a work channel, waits for the token, writes, and returns the buffer to a free channel. The run waits only when both buffers are in flight.
  - Errors. The writer task records its error; the callback raises it as `FrameWriteError` at the next frame or at the end of the solve. `_solve!` has a `try`/`catch` around its loop that ends any frame writer on an error or interrupt and calls `rethrow()`, so the original backtrace is kept. Ending the frames of a failed run never throws: its own errors are logged, and the run's error is raised.
  - One run per `FrameFile`: `open_frames!` claims it atomically, so a second `solve` with the same callback, or an ensemble that shares one callback, is refused with an `ArgumentError`; ensembles build the callback in `prob_func`. In one process, a second `FrameFile` at a path that is being written is refused (a registry of open paths in the JLD2 extension); across processes this is not checked. The path checks run before the claim, so a failed check leaves the `FrameFile` unclaimed. A new `FrameFile` at the path of a finished run replaces its segments, the highest-numbered first, so a kill during the cleanup leaves a prefix of the old run. Starting a run clears a cached reader. The start of a run is under a lock. `reinit!(…; reinit_callbacks = false)` writes no frames and warns once; a time that goes back (a restart without the callbacks' start) is an error. A hand-driven integrator writes until `solve!`; `terminate!(integ)` and then `solve!(integ)` ends the frames early. The callback warns on `saveat` times outside the run and on `save_everystep` volumes over 16 GiB. Runs with derivative parts are refused. The docstring asks to put the callback first in a `CallbackSet`.
- **Kill safety: segments.** JLD2 writes a file's group tables and header only at close, so a killed process leaves an open file unreadable. Two fixes were measured (work area `frame-writer/ckpt/`; Int32 ownership plus 4 cell arrays, 200 frames, ms per frame including all closes):

  | Size | close at the end | reopen `a+` every 5 | every 10 | every 50 | segments of 10 |
  |---|---|---|---|---|---|
  | 1008² | 0.445 | 0.803 | 0.600 | 0.468 | 0.467 |
  | 2016² | 2.231 | 2.607 | 2.389 | 2.256 | 2.265 |

  Reopening costs more as the file grows (close, reopen and one write: 0.45 ms with 10 frames in the file, 0.91 ms with 100, 13.1 ms with 1000, 17.8 ms with 5000) and patches the group headers in place at each close, so a kill during a close can break the whole file. Segments cost the same as one file closed at the end (+1.5 % at 2016²), and a closed segment is never written again. Chosen: segment files `frames-000001.jld2`, … closed every `checkpoint = 10` frames (keyword). A kill loses at most `checkpoint` + 2 frames (a kill while a segment closes loses that whole segment, and at most 2 frames are in the buffers); the reader skips an unreadable last segment with a warning, and refuses an unreadable middle segment. Tested without killing a process: a copy of the directory taken mid-run reads back up to the last checkpoint, and a copy taken before the first checkpoint has no frames (negative control).
- **Format: JLD2 with an `IOStream` writer**, in the extension `CorePottsJLD2Ext` (weak dependency). Measured (20 frames: Int32 ownership n² and 4 cell arrays; minimum of 3; ms per frame, closing included, then with fsync):

  | Size (frame) | JLD2 mmap | JLD2 IOStream | HDF5 chunked | Zarr v2 |
  |---|---|---|---|---|
  | 1008² (4.4 MiB) | 2.26 / 2.46 | 0.54 / 1.47 | 1.03 / 1.87 | 0.71 / 1.59 |
  | 2016² (17.4 MiB) | 6.31 / 6.39 | 2.46 / 6.04 | 3.85 / 7.76 | 2.72 / 5.64 |

  In one run of the JLD2 script, JLD2 `IOStream` equals a raw `write`: 0.44 against 0.44 ms (1008²) and 2.06 against 2.1 ms (2016²); the table's JLD2 column comes from a different run. JLD2's default `MmapIO` is 2.5–4× slower than `IOStream`. Dependency closure (registered, non-stdlib): JLD2 11, HDF5 28 (MPI binaries and HDF5_jll), Zarr 36 (HTTP/AWS stack). Without fsync JLD2 is the fastest; with fsync Zarr is 7 % faster at 2016² (5.64 against 6.04 ms) and JLD2 8 % faster at 1008². JLD2 was chosen as the lightest, and because it stores the state's Julia types natively, so read-back is the exact `CPMState`.
- **Acceptance** (ROCm, Graner tiles, Float32, `CheckerboardCPM` with Moore(1), `julia -t 4`; `solve!` time includes the last frame, the drain and the close; scripts and logs in the work area `frame-writer/bench/`).
  - Long run (pueue `ab`, 2016², 20000 MCS per arm, frames every 10 MCS, 2001 frames, 31.5 GiB in 201 segments; probe every 1000 MCS): off 1.835 ms/MCS, every 10 MCS 1.968 ms/MCS, **+7.2 %**. Per block, the off arm runs 1.82–1.85 ms/MCS (first block 1.67); the writing arm 1.85–2.24 ms/MCS, with peaks of 2.2 ms/MCS in the blocks where the kernel flushed its dirty pages. `Dirty` in `/proc/meminfo` climbs to 3.5 GiB and falls back to near 0 every 2000–3000 MCS (so the data reaches the disk), `Writeback` stays at 0–41 MiB, and RSS stays at 1193–1194 MiB throughout. Under sustained writeback the cost stays within the 10 % target.
  - Short arms, rerun with the off arm in the warm-up (median of 3 interleaved runs; 2000 MCS for every 10 MCS, 300 MCS for every MCS):

    | Size | save off | every 10 MCS | cost | every MCS | cost |
    |---|---|---|---|---|---|
    | 1008² | 0.688 ms/MCS | 0.722 | +5.0 % | 0.782 (off 0.685) | +14.2 % |
    | 2016² | 1.820 ms/MCS | 1.902 | +4.5 % | 4.769 (off 1.818) | +162 % |

    The first round had no off arm in the warm-up; its off arms were slower (1.121 and 1.973 ms/MCS) and its costs were +2.8 % and +5.8 % (every 10 MCS), +17.6 % and +31.4 % (every MCS, against an off arm of 300 MCS). Against the 2000-MCS off arm, that round's every-MCS cost at 2016² was +48.6 %.
  - Every MCS at 2016² is limited by the disk: 17.4 MiB per MCS, and the 3 runs took 5.43, 2.55 and 4.77 ms/MCS. Use it only for short runs.
  - Memory stays flat: RSS 1168–1218 MiB (1008², every 10) and 1250–1338 MiB (2016², every 10), against 1144–1202 and 1169–1276 MiB with saving off.
  - Read-back at 1008² (every 10 MCS, 60 MCS) equals the in-memory saves exactly.
- **Tests.** CorePotts `frames_tests.jl` (9 core items, 1 device item on ROCm), one Multithreaded item (`test/frames_threads_tests.jl`, slow writer on its own thread) and one MakiePotts item. Back-pressure: a slow writer at every MCS gives frames equal to the saves, and a slow writer that fails while the run waits raises `FrameWriteError` (CPU, GPU group, Multithreaded). Laziness: a counting source shows that `record_potts` and `explore_potts` read one frame at a time. Each item has a negative control that can fail (a writer that keeps the buffer, a copy before the first checkpoint, a callback that saves, `renderframes` reading everything first, and others).
- **QA lists.** `frames.jl` gets 3 raw-transfer allowances (the 2 host buffers at the writer's start and the host-to-host copy of a CPU state); a device copy is counted. `pagelock!` is used only in the ROCm extension, so core lists no non-public KA name.
- **Hot path** (for an A/B decision). The only change to existing code is the `try`/`catch` around the loop of `_solve!`: one handler per solve, not per MCS. `step!` and the kernels are unchanged.
- **Gate** (first round, 81d4d44e with GPU): PottsModels 3 shards, LatticeFields, LatticePDE and GPU passed. CorePotts and Potts failed on QA rules only (2 bare `catch` clauses, `pagelock!` non-public, the raw-transfer allowlist), fixed in 88fb0f86.
- **Gate** (review fixes, c5bd5cd7, lanes Potts, Libs and GPU): all passed. CorePotts, MakiePotts, Multithreaded (with the frames item), LatticeFields, LatticePDE, Potts and GPU (with the device frames item) exit 0. Runic check of every tracked `.jl` file: clean.

## D-301 Field compiler: pair tables, more calls, per-field periodicity (2026-11-21)

Branch `lp/f5-features` from 1db3d3bf, one commit per package per item.

- **Pair tables.** `value_at(J, a, b)` in a field term lowers to one flat table read: `J` is stored flat (column-major), each index is clamped into its axis, and index 0 in either argument reads 0, as the host method does. So a computed parameter or field term that reads a pair table keeps the Potts kind semantics: the medium (kind 0) reads 0. The stability bound takes a pair read as two index groups. `prob.ps[J]` reads a matrix; `remake`, `setp` and `integ.ps` take a matrix or its flat vector (column-major). A vector parameter read with two indices stays refused.
- **Bug fixed.** A literal entry `J[1, 2]` read flat entry 1 of the table (the first index only). It now reads entry (1, 2) through `LinearIndices`, and matrix tables keep their shape on read and write (LatticeFields `TableSlot`).
- **Calls.** `sign`, `mod` and `rem` are IR calls (`call_arity` gives 2 for `mod` and `rem`), with Base's float methods as their bodies. `clamp(x, lo, hi)` lowers as Base defines it, `ifelse(x > hi, hi, ifelse(x < lo, lo, x))`, so the sign of a zero matches. `min` and `max` were already lowered. The interval evaluator bounds the four calls, so the stability bound reads them. For the reaction stiffness, `mod` and `rem` are rewritten through `floor` and `ceil` before the symbolic derivative, which would otherwise be NaN at the jumps.
- **Calls still refused.** Special functions (`erf`) and functions registered with `@register_symbolic`: they have no device body that KernelAbstractions can compile on every backend, and no interval rule for the bound. The refusal names the supported calls. `lowers_call` is the one allowlist that Potts and LatticePDE share.
- **Per-field periodicity.** A periodic pair makes its own field wrap on that axis; other fields stay closed there, with their face conditions or zero flux. In LatticeFields, each `FieldDecl` carries `periodic::NTuple{N,Bool}` (`field!(…; periodic)`, read with `fieldperiodic`); the program's flags are the default for a field declared without its own. Resolution and emission (wrap or clamp and ghost per axis) read the field's flags. Each implicit field row builds a `CellOperator` with its own flags, so multigrid uses the field's coarsening, and PCG may deflate the constant mode of each row where it is an eigenvector (`deflatable`: no mask, no Dirichlet or Robin face, a constant shift), periodic or closed, and of no other row. No solver kernel changed.
- **Reads across fields of different periodicity.** A read of a state field follows that field's own conditions, in every equation that reads it: `laplacian(c)` in the rate of `d` wraps where `c` wraps and takes the faces of `c` where `c` is closed, as in MethodOfLines. Another group's field read here (a cut input) keeps its own flags too: a group marks it cut when a spatial operator reads it or a term reads it at an offset (`c(t, x + dx, y)` in a map), so a grouped route (`FieldGroups`, Potts groups) reads it as the whole system does.
  - An aux field wraps where the fields it reads wrap (through other aux fields). So `K ~ k * d` keeps the zero-flux face of `d` in `DivKGrad(:arithmetic)(K, d)`. If those fields differ on an axis (`K ~ c + d`), a neighbor read of the aux field on that axis is refused, naming the aux field and each field with its rule. A read at its own site compiles.
  - LatticePDE sets the program's flags to the agreement of the state fields: an axis wraps only where every field wraps. Inputs, the domain mask, and an aux field that reads no field take these flags, so no closed field reads wrapped values. Face, mask and rate fields take their own field's flags. For a system whose fields all wrap alike, the agreement equals the old "any field wraps" value, so its program is unchanged.
  - Choice: an offset read of an input (or of an aux field that reads no field) is not keyed per reader. Emission resolves a read by the read field's flags, and a fused kernel can store fields of different periodicity, so keying would need one copy of the input per periodicity. Instead, a neighbor read of such a field by a reader whose flags differ from the agreement on that axis (a field that wraps where another is closed) is refused, naming the reader and the input. A reader that is closed there reads it as it would alone. Only reads that reach neighbor sites count: an offset, or a read of a finer level (a fold over the children). A read of a coarser field at the node of the site's block compiles. A `domain` with fields that differ on an axis is refused for the same reason: each field reads the mask at its neighbors. In Potts, a periodic pair on an axis the lattice closes and a face condition on an axis the lattice wraps both compile; the lattice's pairs are added only on the axes where a field has no condition of its own.
- **Periodicity still refused.** A face condition and a periodic pair of the same field on the same axis, a pair that joins two different fields, a pair on an axis the lattice lacks, and the mixed-axis reads above.
- **Smaller fixes.** A matrix written to a matrix table must have its shape (a transposed matrix of the same length is refused). A literal entry takes one 1-based integer literal per axis inside the table, refused through the lowering error otherwise. So a literal index 0 (`T[0]`), which read 0 before, is now refused; Symbolics already refuses it for a declared `T[1:n]`, and no field term in the repository uses it (the kind-table read `J[0, 1]` in the PottsModels computed-defaults test is in a model without fields, evaluated by Potts on the host). `value_at(T, 0)` still reads 0. The interval rule of `clamp` takes the hull of both orders, so crossed bounds are covered; `mod` and `rem` bound nothing when the divisor's interval holds 0 or is infinite. The coupled growth refusal of `QuasiSteady` names the causes when the rows have no common modes (a coefficient that varies by site, rows that differ in periodicity or faces, a hexagonal lattice), where the Arnoldi estimate decides.
- **Tests.** `pair_tables_tests.jl`, `calls_tests.jl` and `field_periodicity_tests.jl` (LatticePDE), the IR typing item (LatticeFields), and `fields_bcs_tests.jl` (Potts).
  - Oracles: per-site reads against the host `value_at` (also at negative indices) and against the table written out by `ifelse`; the four calls per site against Base in Float64 and Float32, bitwise with `isequal` (signed zeros, `sign(-0.0)`); two fields of different periodicity against the two one-field systems, bitwise (explicit, with the substep count asserted) and to 1e-10 (implicit PCG and multigrid, also with a Dirichlet face on the closed field so only one row deflates) or 1e-8 (`QuasiSteady`); `K ~ kp * d` and an input read by the closed field against the one-field system, bitwise; a coupled pair that reads each other through `laplacian` against a hand five-point rate at the edge sites, and explicit against `BackwardEuler` with the gap shrinking as dt; `mod` and `rem` on the implicit route against the explicit one; a coupled field periodic on a closed lattice, and one closed by a face on a periodic lattice, against the same `PDESystem` discretized standalone, bitwise.
  - Properties: mass of the periodic field kept to 1e-13; the steady periodic field balances its source; the bound grows with a pair-table entry and is held by `clamp`, `mod`, `rem` and `sign`; `value_at(J, a, a)` reads two index groups, so a negative entry no site reads is not refused.
  - Number types and devices: Float32 and a Dual parameter for each item. ROCm runs equal the host: the calls bitwise, pair tables to rtol 1e-5, and two fields of different periodicity to rtol 1e-4 (Float32, explicit and `BackwardEuler`).
  - Negative controls: a field closed on x differs from it wrapped; the coupled periodic run differs from the closed one; the cross read with the reader's rule gives another rate; an unclamped coefficient, and `mod` or `rem` at a large divisor, raise the bound; each refusal has a control that compiles.
- **Frozen-test edits** (standing OK 2026-11-05). Five tests asserted the old periodicity refusals; each now asserts the new behavior or a refusal that remains. No assertion was weakened.
  - LatticePDE `discretize_tests.jl`, "periodicity covers map fields": expected "periodicity is per axis"; now compiles.
  - LatticePDE `discretize_tests.jl`, "keys by operation, refusals, wrong bcs": a pair for one of two fields was refused; now compiles. The face plus pair of one field on one axis stays refused there.
  - Potts `fields_bcs_tests.jl`, "the refusals, each with its route": expected a pair on a closed lattice to be refused. Replaced by "a field periodic where the lattice is closed, closed where it wraps" (oracle: the standalone LatticePDE run). The test model `_Fp8x6` gains a `boundary` structural parameter.
  - Potts `fields_couple_names_tests.jl`, "a PDESystem's condition is named in its refusal": its refused condition was a face on a periodic lattice. It is now a face on a field whose equation has no spatial operator, which stays refused and is named the same way (`CeB.face` and `CePeriodic` become `CeB.nolap` and `CeNoLap`).
  - PottsModels `boundary_schedule_tests.jl`, "@boundary and @schedule errors name the offender": expected a Dirichlet face on the periodic y axis to be refused. Now checks the run against the file's hand FTCS step with y closed, and that the step with y wrapped misses it.

## D-302 MakiePotts frame recipes redraw on any attribute change (2026-11-21)

`PottsPlot`, `PottsVolume` and `PottsBoundaries` build their children's inputs with `map!` on Makie's compute graph instead of `lift`. Before, a change of a non-argument attribute after plotting (`medium_color`) did not reach the image or the volume's colormap; a test now checks that it does. The graph is lazy, so the frame and attributes given at creation are checked when the plot is made and throw their own error (`InvalidRenderFrameError`, `ArgumentError`). An invalid value set after creation throws when the plot next resolves, wrapped in Makie's `ResolveException`. The recipe docstrings say so. The repository has no NEWS file, so this note stands for one.

## D-325 Field docs, part 2: committed convergence data, numbered decision ids, amended-by notes (2026-11-21; user rulings R2, R3, R4 and R7 of 2026-11-20)

The user ruled on the field-docs plan (`research/field-compiler/c10/C10-plan.md` §9 and §10) on 2026-11-20:

- **R3: committed convergence data.** The convergence cases of the LatticePDE tests are in `lib/LatticePDE/test/shared/convergence_cases.jl`; the tests assert on them as before. `lib/LatticePDE/test/write_convergence_data.jl` writes the 11 cases (5 steppers, 6 spatial operators: method, problem, grid sizes, steps, max-norm errors, observed and expected orders) to `docs/src/fields/convergence.toml`. Each convergence test item checks that file against what it computes (relative tolerance 1e-4), and one item checks the case list, with negative controls for a perturbed error, a changed expected order and a missing case on either side. The page `docs/src/fields/convergence.md` builds its table and log-log plot from the file, with no solve at docs build time.
- **R2: number the placeholder ids.** The 27 headings with placeholder ids (D-C6 to D-INT-1, kept "for now" by D-286) are D-266 to D-270, then D-303 to D-324, in file order. Each heading keeps its old id as "(formerly …)", so old notes still resolve. References in `docs/design` and one test file follow. "D-C9" (cited in D-309, D-322 and the cutover record) was never an entry and is unchanged.
- **R4: amended-by notes.** Each older entry that a field-compiler entry amends or supersedes has one line under its heading: D-015, D-016, D-039, D-051, D-075, D-077, D-101, D-107, D-112, D-115, D-116, D-117 (D-312 lists it but keeps its rules; the note says what did change), D-133, D-137 (superseded), D-145 and D-160. Not noted: D-159 (D-256 and D-317 keep its wording; the amendment the design proposed did not happen), D-165 and D-242 (no field-compiler entry records a change), and D-098, D-164, D-176 and D-237 (only their frozen files changed, and D-275 removed the frozen mechanism).
- **R7.** The stale branch `lp/c10` is deleted after this work merges.

## D-326 Docstrings follow the SciMLStyle template; a public name nothing outside its package uses is internal (2026-11-21; user ruling 2026-11-21, public surface option B)

- **Docstring batch.** Every exported and public name of the monorepo packages has a docstring in the SciMLStyle template: the signature, one summary sentence, then `# Arguments`, `# Keywords`, `# Returns`, `# Fields` and `Throws` lines where they apply, and "See also". Algorithm constructors are documented in the OrdinaryDiffEq and LinearSolve form: the constructor with its keywords and defaults, what the method does, and the keywords listed. Internal names are untouched. The work came in three waves: LatticeFields and LatticePDE; CorePotts; then Potts, MakiePotts, PottsModels and PottsModels.Analysis.
- **Public surface rule (option B).** A name that is public but not exported, and that nothing outside its own package's source uses (tests and design notes do not count), loses `public`. It stays public when it is user-facing: named in a user docs page, a hook users extend, the return type or error type of a public function, or an extension point of the ModelingToolkit/SciML abstract-system interface that a downstream package or front end needs. There is no allowlist: each name is decided by this rule. Every docstring is kept as internal documentation, and a docstring link to an unmarked name becomes plain code.
- **Unmarked in a77bca96.** LatticeFields.Problems: `cover_text`, `steady_gain_words`, `coupling_unseen_text`, `computed_slot`, `check_values`, `check_inputs_set`, `upload_inputs!`, `clamp_now!`, `remake_params`, `remake_u0`, `with_values`, `StateView`, `RHSLaunch`, `ImplicitRow`, `StatusTotals`, `EulerRule`. LatticeFields.IR: `KernelBuilder`, `print_program`, `FACE_RTOL`. LatticePDE: `euler_update`, `steady_sign`, `steady_form`, `OPERATOR_BUILDS`. CorePotts: `CHECKPOINT_FORMAT`, `GlobalBoard`, `GlobalLocal`, `phase_context`, `shell_mask`, `shell_owners`, `ShellRead`, `STATUS_SUM_RANGE`. Kept there: `typewith`, `check_setp` and `rhs_tables` (the OrdinaryDiffEqCore extension uses them qualified) and `nbuffers` (an algorithm hook that tests in other packages extend).
- **Unmarked in the follow-up commit.** Potts: `resolve` (a one-line reader of a `FieldBinding`, used by one test only).
- **Kept public in the follow-up review.** Potts: `wrap_system`, `PottsPart` and `part` (the `PottsSystem` docstring names `wrap_system` as a constructor; together they are the front-end extension point, and `PottsPart` is its argument and the return type of `part`); `FieldBinding` (the element type of the `bindings` keyword of `PottsPart`, which only a front end fills); `LatticeSpec` (the lattice argument of the `paint!` layout hook); `PottsEntity` (the `potts_entity` metadata key, read with MTK's metadata API); `is_kind` (the `couple` docstring and its error messages tell users to write it). MakiePotts: `LegendEntry` (the element type of what `legend_entries` returns); `field_frames` and its return type `FieldFrames` (a user-facing read of a field solution's saves).

## D-327 Fortuna: the paper's extension-only drive and the supplement's concentric start (2026-11-21; coordinator ruling on the review of the Fortuna port, under the user's paper-over-code rule of 2026-10-09; amends D-067 item C7)

D-067 (2026-09-30) made the code's two-direction chemotaxis the default for 14a. It predates the paper-over-code rule (2026-10-09): the paper wins over the authors' code, and the code is research evidence only.

- **Drive.** `FortunaMigration` applies Eq 7 as printed: the F-actin term `λ_F (F(target) − F(source))` acts on extensions only (a lamellipodium site copied into the medium). The authors' code form, which also acts on retractions (the medium copied into a lamellipodium), stays as the structural option `drive = :extension_retraction`, a keyword on the model, not a model-named path in core.
- **Start.** `fortuna_layout` builds the start that the supplement states (14a-S1, p. 6): two concentric balls centered at `(L_x/2, L_y/2, L_z/2)`, that is `(L/2 + 1, L/2 + 1, L_z/2 + 1)` in 1-based sites. The ruled sizing stays: the cytoplasm ball holds the cytoplasm target plus 216 nucleus sites, the nucleus ball has the volume of 216 sites, both strict (`d < r`). The authors' code start (a ball resting on the substrate with a 6³ nucleus box) is no longer the default; the tests keep it as a hand state for the mechanism items.
- **Consequences.** The cell starts off the substrate (a gap of 1 to 4 medium layers over the twelve (R, φ_l)) and settles by its own fluctuations before the first protrusion. Probes at seed 1: the first lamellipodium appears at MCS 1 to 107 for R = 10 and 15, at MCS 14 and 278 for R = 20 with φ_l = 0.05 and 0.2, and at MCS 5075 for R = 20, φ_l = 0.3; at that set seeds 2 to 4 had not reached the substrate by MCS 12500, when the probes stopped. The first short-tier run at this start and drive (c = 0.1) failed one check: the mean nucleus displacement of the first set was 19.8 sites against the bound of 20 (2R). The coordinator decides whether the delay and the slower first set are acceptable. The polarization at t = 0 is 0 (concentric), not √0.5. The nucleus ball has 203 sites where the center falls on a site in z (R = 20), 216 otherwise.
- **Record.** Both changes are rows of the model page's differences table and items of the docstring's list. No FULL record existed, so nothing is re-run.

Amended by D-328: the start's outer ball has radius R (the whole cell volume), not the cytoplasm target plus 216; the probe data above are for the earlier sizing.

## D-328 Fortuna: the start's outer ball has radius R (2026-11-21; user ruling; amends D-327, item Start)

The user ruled the start sizing: the paper's concentric spheres centered at `L_z/2`, with the outer ball of radius R, the whole cell volume `V = (4π/3)R³`. This replaces the earlier sizing ruling (the cytoplasm target plus 216 nucleus sites).

- **Start.** `fortuna_layout(R, sys)` paints a strict ball of radius R and a strict nucleus ball of 216 sites, both centered at `(L/2 + 1, L/2 + 1, R + 3/2)` (see Discretization), then the substrate (z = 1) and the lid (z = L_z) over them. The volumes relax to the targets `(1 − φ_n − φ_l)V`, `φ_n V` and `φ_l V`, which do not change. The φ_l argument is gone, as it no longer sizes anything.
- **L_z check.** `fortuna_lattice` gives L_z = trunc(2.1R): 21 at R = 10 and 42 at R = 20, equal to 2.1R, but 31 at R = 15, against 2.1R = 31.5. Not changed; reported to the coordinator.
- **Discretization: tangent placement** (coordinator ruling, 2026-11-21). With `L_z = 2.1R` and the center at `L_z/2`, the paper's sphere leaves 0.05R below it: it rests on the substrate in the continuum. On the lattice, the center at `L_z/2 + 1` with the strict `d < R` left one empty layer at R = 20 (z = 3 to 41), while R = 10 and 15 reached z = 2. Nothing closes such a gap: J_substrate–cytoplasm = J_medium–cytoplasm = 20. So the center sits R above the substrate's top face (z = 3/2), and the lowest layer is z = 2 for every R. The x and y centering, the radius R, the strict inequality and the concentric 216-site nucleus stay. The center moves only at R = 20 (z = 22 to 21.5); at R = 10 and 15 it is the same as before (11.5, 16.5).
- **Geometry.** The top layer of the ball is z = 2R + 1. The lid cuts it at R = 10 (z = 21 = L_z, 29 sites) and R = 15 (z = 31 = L_z, 45 sites), not at R = 20 (top z = 41, L_z = 42). The ball has protrusion candidates at z = 2 at t = 0 for every R. The nucleus ball now has 216 sites at all twelve (R, φ_l).
- **Probes, center at `L_z/2 + 1`** (superseded; scratch scripts and logs, not in git). R = 20, φ_l = 0.3, seeds 1 to 4, cap 2000 MCS: no seed made a lamellipodium. At seed 1 the cell shrinks from 33371 to about 23450 sites (the target is 0.7V) within 100 MCS, and its lowest layer rises from z = 3 to z = 4 or 5, where it stays to MCS 1000. At R = 20, φ_l = 0.05 (target 0.95V), seed 1 makes its first lamellipodium by MCS 100. At R = 10 the ball has protrusion candidates at t = 0, and the short-run test sees a lamellipodium by MCS 50. So the ruled start touches early where the targets are close to V, but not at R = 20 with φ_l = 0.3. The coordinator decides.
- **Probes, tangent start** (cap 2000 MCS). Every probe made its first lamellipodium at MCS 1: R = 20 with φ_l = 0.3 (seeds 1 to 4) and 0.05 (seeds 1, 2), R = 15 with φ_l = 0.05 (seeds 1, 2). The lowest cytoplasm layer at MCS 100/500/1000: 10/9/9, 11/9/8, 10/10/9 and 10/9/8 at R = 20, φ_l = 0.3; 4/2/2 twice at R = 20, φ_l = 0.05; 2/2/2 twice at R = 15, φ_l = 0.05. At φ_l = 0.3 the lamellipodium (target 0.3V) presumably fills the layers under the cytoplasm; the probe did not record the lamellipodium's layers.
- **Relaxation.** From MCS 50 on, the cytoplasm stays within 0.3 % of its target and the nucleus within 2.3 % (R = 10 with φ_l = 0.05 and 0.3, R = 15 with φ_l = 0.1, two seeds each, to MCS 1000). The start test's 2 % band on the cytoplasm count is replaced by a check that both volumes stay within 3 % of the targets from MCS 100 to 500 in the short run. The short run's ΔH self-check bound goes from 10⁻⁹ to 10⁻⁸: the start's volume energy is about 5 × 10⁶, where one ulp is about 10⁻⁹ (measured 1.07 × 10⁻⁹).
- **Record.** The model page's Start row, the docstring list and the status deviation say the same. The page's numbers change with the start. No FULL record existed.

## D-329 Ordered relationships and angle terms: chains, exact three-member ΔH, sequential solver only (2026-11-22; user rulings of 2026-11-22 on the Starruß curvature term; implements the ordered part of D-075 R9 and api-synthesis §2.8)
Amended by D-332 ("Solvers": one model path; angle terms run on `CheckerboardCPM`, CPU and device, through the read layer; the refusal is lifted when it lands).
- **API.** `@relationship chain(cell, cell) ordered = true` (capacity 2; any other capacity is an `ArgumentError`). `prev(chain, c)`, `next(chain, c)` (references, 0 at a head or tail), `rank(chain, c)` (1 at a head and for a cell in no link) and `linked(rel, a, b)` (any relationship) are readable where references are. The energy domain `angles(chain) => E` sums `E` over every member with both neighbors and binds `pivot`, `a` (its predecessor), `b` (its successor), `angle` (at the pivot, in [0, π]) and `curvature` (1/R of the circle through the three centroids, Starruß Eq 2). Both use minimum-image arms, embedded on hexagonal lattices. The reserved names are `prev`, `next`, `rank`, `linked` and `angles` (vocabulary) and `pivot`, `angle` and `curvature` (bound in angle terms only; elsewhere a `PottsCompileError` names the angle-term scope); none can name a parameter or a variable. The arguments of `prev`, `next` and `rank` must be cells (`old`, `new`, `id`, a reference, a fold's cell, `a`, `b`, `pivot`); anything else is a `PottsCompileError` at compile time. An id outside the store reads 0 in all three. `rank` walks the predecessors, so each read costs one step per member ahead of the cell. CorePotts gains `add_chain_link!`, `chain_prev`, `chain_next`, `chain_rank`, `pivot_angle`, `menger_curvature`, and for model compilers `angle_at` and `check_algorithm`.
- **Store (deviation from §2.8).** No rank column. The degree-2 link store gives its slots fixed roles: slot 1 is the predecessor, slot 2 the successor. Only `add_chain_link!` adds links, and it refuses a second predecessor or successor and a cycle; removal zeroes slots in place, so the roles survive every existing removal path. The rank is found by walking predecessors, so it can never go stale after an unlink or a death. A stored rank would need renumbering on every unlink; chains in the target models are short.
- **Links.** An initial pair `(x, y)` makes `y` the successor of `x`; a branch or cycle is an `ArgumentError`. `@link chain when = cond` links from the cell for which `cond(a, b)` holds to the other and skips a link that would branch or close a chain, as a full unordered row skips a link. When `cond` holds both ways, the cell with the lower id is the predecessor.
- **Unlink and death.** Removing `x → y` makes `y` the head of the rest of its chain, ranked again from 1. A cell squeezed out by copies keeps its place until the next `@link` or `@unlink` phase of the relationship drops its links (`alive` is false and its triples add no energy); with no such rule it stays, as in every relationship. Chosen over dropping it at death because it is the existing rule for all relationships, the energy is consistent either way (dead members add nothing), and a chain read through a dead member still finds its neighbors; a cell removed by the lifecycle loses its links at once; daughters start unlinked.
- **ΔH.** A copy shifts the centroids of `old` and `new`. Every triple containing either has its pivot in {`old`, `prev(old)`, `next(old)`, `new`, `prev(new)`, `next(new)`}; `angle_at` enumerates these six candidates once each, skips missing or dead members, and evaluates the term before and after with both shifts (a killing copy drops the triples of `old`). The generated `total_energy` sums over all triples with alive members, so the ΔH self-check covers the term.
- **Solvers.** Only `SequentialCPM` runs a model with an angle term. `check_algorithm` makes `init`/`solve` throw an `ArgumentError` naming `SequentialCPM()` on any other algorithm (checkerboard on the CPU or a GPU): the ΔH reads two-hop neighbors' centroids, which another block may move, and the footprint machinery has no two-hop read claims. The `capacity > 2` "all pairs" form and `directed = true` of §2.8 are not built.
- **Propulsion (Starruß Eq 9).** Expressible since D-330: a drive reads the normalized `separation` of `prev` and `next` (the head and tail use their one neighbor). The test checks it against a hand computation of the centroids before the copy and runs it on `CheckerboardCPM`.
- **Tests.** `test/ordered_relationships_tests.jl`: rank/prev/next properties under random links and unlinks, the symbolic reads against the store, ΔH against brute-force total-energy differences and an independent circumradius oracle (square closed, periodic seam, periodic hexagonal), negative controls that drop the curvature or the angle part and that ignore the shift of `new` (each must change a clear fraction of copies), an independent `acos` and Heron oracle for the angle part, a deterministic case with killing copies and a dead linked member, the geometry helpers, the Eq 9 drive, and the refusals. The codegen helper is `_chain_triple_geometry` (no clash with CorePotts names). A comment in the PottsModels Merks acceptance test was rewrapped to pass the 92-column QA check.

## D-330 Drives read referenced centroids before the copy (2026-11-22; user ruling of 2026-11-22 on Starruß propulsion; amends D-243)
Amended by D-332: on `CheckerboardCPM` these reads are live and unprotected today, on both backends; under D-332 they are read sets and follow the algorithm's read policy.
- **Rule.** A `@drive` may read `centroid(c, k)` and `separation(a, b)` of cells named through references: `CellRef` fields and `prev` and `next` of an ordered relationship. They read the centroids before the copy. This holds on every solver where drives already read live state, `CheckerboardCPM` on the CPU and GPU included.
- **Still refused.** Energies (no ΔH for the shift, D-032), constraints, on-copy updates and the `@sweep` temperature. `mtkcompile` names the scope in a `PottsCompileError`.
- **Cost.** Only models that use the reads pay for them; the 96 generated functions of the reference models are unchanged against the parent commit (path comments stripped).
- **Tests.** `test/ref_helpers_tests.jl` turns the drive refusals into positive builds and refuses the energy, constraint and on-copy forms; `test/ordered_relationships_tests.jl` checks the Starruß Eq 9 drive against a hand computation.

## D-331 Fortuna: the polarization study of Thomas et al. (2022) as options of the same model (2026-11-22; agent choices under the paper-over-code rule, coordinator defaults and user rulings P1, P6 of 2026-11-22; bands set before any full-run data)

Thomas et al. (2022, Physica A 587:126511) restate the Fortuna model. Each difference that spec §3 lists is an option of `FortunaMigration` or `fortuna_layout`, or a rule of the reproduction protocol. The defaults of D-327 and D-328 do not change.

- **F-actin source (Eq 9).** The structural keyword `factin_source`: `:substrate_contact` (the default; Fortuna et al. Eq 6 and the authors' code) or `:all_lamellipodium` (every lamellipodium site, as Eq 9 prints it). Any other value throws an `ArgumentError`.
- **Start (coordinator default).** `fortuna_layout(R, sys; nucleus = :cube)`: the outer ball of D-328 with a 6³ nucleus cube, the size of the authors' cube (the paper gives none). With m = L/2 + 1 it spans m−3:m+2 in x and y (half a site off center, so Π_CN−N = (0.5, 0.5) at t = 0) and R−1:R+4 in z, centered on R + 3/2. The authors' code places its cube with `range(-3, 3)` around an integer center on all three axes, so our z placement differs from theirs by half a site.
- **Drive (Eq 8, coordinator default).** "On the lamellipodium–medium boundary" does not say which copies. The default stays extensions only (D-327).
- **Tracked point and u_∥ (coordinator defaults).** The tracked point is the nucleus center of mass in xy, the point that Fortuna et al. fitted S on; the paper says only "the cell position". u_∥ is Eq 16 as printed (Π·u, not divided by |Π|); `unit = true` divides. ξ uses the unsigned angle θ ∈ [0, π], σθ the signed angle. The record also has u_∥ on the CN track r_CN = r_N + Π_CN−N as info (`upar_cn1`, `upar_cn10`), built from the nucleus centroid and Π_CN−N (the recorded cx, cy are the cytoplasm centroid, a different point): Π_CN−N contains −r_N, so short-time nucleus jitter enters u_∥ on the nucleus track, and the CN track shows how much the result depends on the tracked point. On the CN track u_∥ gains ⟨Π·ΔΠ⟩/δ, negative when Π turns (the protocol test checks this identity).
- **Protocol.** In `reproductions/data/14/polarization_protocol.jl`: a 1000-MCS warm-up, every MCS recorded, the 36 sets with 10 replicates of 10⁵ MCS, and c taken from the Fortuna calibration ("as in Ref. [9]").
- **Fig 5 (user ruling P1).** `optimal_interval` reproduces both printed Δτ_opt values to 0.001. The tests hold the α_opt law to 3 % (it holds to 1 %) and the Δτ_opt power law to 20 %: it differs by up to 16 % at the smallest S. The cause is the paper's fit, a least-squares fit of a·S^b in linear space over the S values of Table 2, which weights the large Δτ. Our refit over those S gives 1.948·S^0.4575 (R² 0.9993) against the printed 1.932·S^0.455; a log-space fit gives b ≈ 0.479. A test checks the linear-space refit: a within 1.5 % of 1.932, b within 0.005 of 0.455, R² > 0.999.
- **Δτ_opt rows (review major 1).** A fixed ±30 % band fails often on a perfect model: at the polarized set SP ≈ 9 MCS, below the 50-MCS fit grid, so the fit resolves S weakly, and the paper's value is itself one fit. The band now comes from the sampling spread. Pass if |log(Δτ_ours/Δτ_paper)| ≤ 1.96·√(σ_boot²·n/(n−1) + σ_ref²). σ_boot is the standard deviation of log Δτ_opt over 200 bootstrap resamples of our replicates. σ_ref is the spread of the paper's single fit, pre-registered as the standard deviation of log Δτ_opt of one fit of the ideal modified Fürth process at the set's Table 2 S, P, D with the protocol's sampling (200 StableRNG seeds): 0.187 at (15, 0.10, 200), S = 3.93e-4, and 0.151 at (15, 0.30, 150), S = 9.46e-2. On 200 pairs of independent ideal fits the expected false-FAIL rate is 5.5 % and 7.5 % (0 % against the true value); a factor-2 error still passes 16.5 % and 2 % of the time. A protocol test repeats this at both gating sets on 12 pairs (30-resample bootstrap) and checks σ_ref on 60 seeds. These numbers come from the ideal process only; no full-run data existed when the band was set.
- **u_∥ convergence rows (user ruling P6, review major 2).** Pass if |u_∥(1) − u_∥(10)| ≤ 0.10·|u_∥(10)| or the change is below 1.96 replicate standard errors (the standard error of the per-replicate change over the 10 replicates), on all R = 15 sets. The SE multiplier is the constant `UPAR_SE_MULT` = 1.96 (user ruling 2026-11-22, set before any data: at 1 SE a converged u_∥ on a weak set passes only about 68% of the time). A non-finite value fails the row. The relative band alone has no noise floor where u_∥ is near 0.
- **Trend rows (spec P4, P5).** The spec asks for "the same monotonic trends". The rule is tightened from "≥ 2 of 3 λ_F curves" to all 3 curves. The remaining relaxation is deliberate: a curve's trend is the sign of Kendall's τ over its four φ points, not strict monotonicity, so one swapped pair still passes.

## D-332 Parallel-first mechanisms: one model path, a read policy per algorithm, one lifecycle planner, tiered kinetic checks (2026-11-22; user rulings of 2026-11-22, revised in place the same day after the design review `~/lpwork/d332-review/review.md`, before any code; amends D-051 item 5, D-065 Q7, D-075 (the time-boxed D-051 item 5 exceptions), D-271, D-329 "Solvers", D-330 and the sequential-only parts of the 2026-11-22 model-list rulings)

Amended by D-343 (2026-11-27): one read path on the CPU, no cost threshold; `:exact` is the default for every model after a fresh A/B; `:snapshot` and `:live` are deferred.
Amended by D-344 and D-345 (2026-11-27): P1 gains a moment pre-stage for a retire into a dividing `ref`, and `@create` takes sites from any owner not in an event, in its own round.
Amended by D-351 and D-352 (2026-11-27): the one planner is the staged lifecycle pipeline, with no host hooks in the lifecycle.
Amended by D-346 (2026-11-27): Q4 is closed; item 11's contact fractions are count trackers read before the sweep, with no neighbor loop at copy time.
Amended by D-354 (2026-11-27): "Read sets": a cluster root joins W (the write set) only if a copy-time term reads it or the commit adds non-integer floats to it, and only for the roots of the copy zone's cells; R comes from the copy-zone cells, not every box cell. "Reads": the device form of `:exact` is rounds only. "Hastings ratio" and Q5: Hastings-corrected proposals with `skip_interior` are allowed on every algorithm, `CheckerboardCPM` included; Q5 is closed.
Amended by D-358 (2026-11-28): "Hastings ratio": `skip_interior` adds no n/n′ factor; its skipped picks are counted, so the D-332 ratio is exact on every algorithm (exact-kernel evidence in D-358).

- **Design record.** `docs/design/research/parallel-mechanisms.md`.
- **One model path.** Every model has one generated code path, and it runs under every algorithm: `SequentialCPM` (CPU only) and `CheckerboardCPM` on the CPU and a device. Nothing is refused per algorithm. This replaces D-051 item 5's exception list and reverses the earlier 2026-11-22 rulings that allowed sequential-only forms for the Zajac tensor energy, the FBCA neighbor-site writes and the Starruß angle terms. D-329's refusal of non-sequential algorithms for angle terms is lifted when the read layer lands.
- **State.** Every shared cell quantity that a copy-time term reads is a running sum that a commit only adds to (N, Σx, Σy, Σz, Σx², Σy², Σxy and the other second moments, perimeter, contact counts, a per-pair contact store where needed). The adds are plain on `SequentialCPM` and atomic on parallel backends, from one KernelAbstractions and Atomix source. Position sums are integers, so they are exact and independent of order. Centroid, axis, angle and curvature are computed on read. The per-pair store has a fixed maximum degree per cell, overflow in the status word, and slots freed only between sweeps.
- **Read sets (amends D-065 Q7 and D-271).** The compiler emits each copy-time term's read set, and the set is complete: the copy's two cells; contact neighbors for terms that read neighbor state; link partners of every relationship whose terms read partner state, ordered and unordered (`link_delta`); cluster roots for cluster aggregates; cells reached through references. Read sets cover only state that copies change; link topology and `rank` are constant inside a sweep. Reference-write rule: in a model with extra read sets, a copy-time reference write may target only `old`, `new`, `id` or 0; anything else is a typed `PottsCompileError` naming the rule (no model uses such writes today). A copy-time term may read model-level state only if no copy writes it (user ruling 2026-11-22); the compiler enforces it.
- **Reads.** Generated code reads other cells' state through one accessor whose read policy is a type parameter chosen by the algorithm. A model without extra read sets compiles to the same generated code as today under every policy (A/B required). `SequentialCPM` is always exact. `CheckerboardCPM(reads = :exact | :snapshot | :live)`:
  - `:exact`, priority rounds, for every model. Each work item gets a unique random key per phase (a bijective keyed mix of the block index; the counter RNG on its own stream keyed by MCS and phase). Each round rebuilds W (the item's box cells and the third cells of pair aggregates) and R (the read sets of W) from the current state, marks them by atomic min, and runs every item with no remaining conflicting item of smaller key; check and run share one launch (the argument is in the record). A mark is a round token over the key. The token is one global counter, decremented every round across phases and MCS, with a `fill!` when it reaches 0; a token that restarted each phase would let stale marks win the atomic min. Marks are 64-bit (32-bit token and key) on backends with 64-bit atomics (CPU, ROCm, CUDA). On Metal they are 32-bit with the token width t = 32 − ceil(log2(items per phase)) chosen per run (a 1024³ lattice with `parts = 4`, b = 1 has 2^24 items per phase, so t = 8). `init` throws a typed error only when neither fits. Two launches per round. On the CPU the scheduler may run any phase inline in key order instead, by cost, with the same result path by path. The phase then equals a sequential run of all its items in a pseudo-random order. Inline paths (`cache.inline`, small block counts, conflict phases) take the same order. Copy-level connectivity deferrals are the named exception. For a model without extra read sets, W is the cells in the item's box and conflicts are same-cell only; `:exact` changes its scheduler, not its code, and makes device runs exact for cells wider than the spacing. It costs something only when chosen. Region: per model with extra read sets, chosen from a measured sweep of rounds × launch cost against kinetics; tier 2 runs at that region, recorded in the model docs; other models keep today's default.
  - `:snapshot`, a per-phase copy of the read state (lag 1/(k^d · switches) MCS). For models without extra read sets it runs today's path.
  - `:live`, live reads made consistent by a per-cell version word bumped around each commit's adds; a reader retries if a write is in flight or the word changed. Because several device items can commit to one cell at once, the word packs an epoch (high bits, at least 16) and an in-flight writer count (low bits, at least ceil(log2(items per phase + 1))) rather than a single odd or even version (user ruling 2026-11-22). Protocol: the writer issues a release fence after begin and ends with a release add; the reader loads the word with acquire, loads the sums, issues an acquire fence, then loads the word again. `:live` is built on a backend only if Atomix or KernelAbstractions gives a device-wide fence there, which is checked first. Retries are capped; at the cap the reader takes the value as read and counts a "torn read", per block, folded into the solve statistics. Lockstep waits in one wavefront inflate that count, and a large hot cell (Zajac) will see mostly torn reads, so `:live` is expected to fail tier 2 there. For models without extra read sets it runs today's path. Built generically in codegen and CorePotts for every model with extra read sets. CPU reads and writes of shared sums use relaxed atomics, so threaded runs have no data races.
  - `:snapshot` and `:live` are documented deviations, allowed in a model only after tier 2 passes, with their ratios in its deviation table. Defaults: `reads = :exact` on the CPU for every model; on a device, chosen after a measurement of rounds, launch cost and tier 2. The default path is A/B-tested against today's before it becomes the default. The per-MCS lagged director stays a model change, not one of these policies.
- **Exactness.** Only `SequentialCPM` and `:exact` are called exact, and `:exact` only after its tier 2 passes on a minimal case. The scope is every model under `:exact`, apart from copy-level connectivity deferrals. Under `:snapshot` and `:live` the base lockless device path stays inexact for cells wider than the spacing. The D-330 drive reads on `CheckerboardCPM` are live and unprotected today on both backends; they are read sets under this design.
- **One lifecycle planner.** One KernelAbstractions planner on the CPU backend and the device replaces the host (D-035) and device (D-089) planners; `@transition`, `@retire`, `@create`, `@convert`, `@discrete_events` and `@terminate` are built once in it. User rulings of 2026-11-22 for the new rules: (P1) the event precedence in one round is retire and remove, convert, transition, divide, create, then discrete events, then the terminate check; retirement chains and cycles resolve by four pointer-doubling steps (chains of up to 16 links), and the sites of a cell left in a cycle or a longer chain go to the medium, counted in the statistics, deterministically and independent of cell index. (P2) A collective is an ordinary `collective = true` cell; its target is a cell variable changed only by the rule's own update, applied in cell order inside the planner (integer targets may use atomic adds), so generic number types work and results are deterministic. (P3) The planner has a staged form that always launches, and no host fallback. The host planner is deleted only after: the five host behaviors (host hooks as a stage after the planner; a staged form that always launches, with no host fallback (P3); the `SequentialCPM` mobile-site list; Int64 moment scratch where `_atomic64`; a CPU quiet-MCS early exit), the transfer counters (a quiet device MCS at 0 syncs and 0 transfers; the CPU counts re-measured), D-029 statistics, and a CPU A/B of quiet and event MCS. Per-cell operators run one work item or workgroup per cell. FBA solves stay on the host. Random-order operators with write-back run in priority rounds over cells, with the asymmetric read/write conflict test and per-cell LP starts; the result equals the sequential result for the same permutation.
- **Hastings ratio.** For the site-then-unlike-neighbor law with targets uniform over all sites, the ratio is (n_a/u′)/(n_b/u), with u and u′ the unlike-neighbor counts before and after and n_a and n_b the neighbor-owner counts of the two cells.
- **Kinetic checks.** Tier 0, per-copy exactness, plus a deterministic order-invariance test (the items of each phase run inline in several orders must give identical states; a seam fixture differs with read sets disabled) and a host check of the item classification. Tier 1, the exact finite-time oracle extended to each new term and following the random order. Both run at every gate. Tier 2, the kinetics harness on a minimal case per mechanism, once per parallel policy with an A/B, with margins relative to each term's own effect (|parallel − sequential| ≤ 20 % of the `SequentialCPM` with-versus-without effect) and a negative control with a known bias. Tier 3, full-model kinetics, only for checkerboard claims in the paper.
- **Build order.** The lifecycle planner first, with layouts and analysis helpers alongside; lags and small folds when a model needs them; the 14c variant later; then the one-path read layer.
- **Open.** Q1 device `@terminate` cadence; Q2 FBA on the host for device FBCA runs; Q3 the device default read policy (by measurement, read-back syncs included); Settled when the model is built, from its paper: Q4 whether Jafari Nivlouei's neighbor loops run at copy time; Q5 Hastings with `skip_interior`. Settled by the user on 2026-11-22: the CPU default, the `:live` retry cap, `:exact` for all models (former Q6), and P1–P3.

## D-334 Kind tables by kind name, symmetric by default, and kind names in results (2026-11-23; agent design under the roadmap item "Named kind tables and symbolic kinds", with user rulings of 2026-11-23 on symmetry and `Pairs`; amends D-243 E2)
- **Entry lines.** In `@parameters`, `J[k₁, k₂] = v` and `V₀[k] = v` set one entry of a kind table by kind name. The optional line `J[kind, kind] = d` gives the value of every entry not listed; without it every entry must be listed. The matrix form and the entry lines lower through one function (`Potts._kind_table`) to the same array, so the parameter object and generated code are identical. A scalar value for a whole table fills it.
- **Symmetric by default.** Every two-kind table is symmetric unless declared `J[kind, kind] = …, [symmetric = false]` (the option is kept in the parameter's metadata). A symmetric entry sets both sides. Symmetry is checked on every value: the matrix form at model build, computed entries at problem build, and `remake`, setters and operating points. Before, only contact tables (`J[kind, neighbor_kind]`) were checked, at problem build. This is a breaking change for asymmetric matrices of other tables, kept by user ruling; the only ones in the repo were in the frozen acceptance tests below. An index that is not a kind name (`J[2, 2] = …`, once accepted because the index was ignored) is refused with a hint to write `J[kind, kind]`.
- **Pairs removed (user ruling).** `Pairs` (D-243 E2) is deleted with no shim or alias: its type, docstring, `Potts.DSL` binding, docs and the tests that existed only for it. The Fortuna model, the FrontCrawler test model and the E2 acceptance fixtures use entry lines.
- **One table form on every front end.** `remake`, setters, operating points and constructor keywords accept the same values, all through `_kind_table`: an array (the whole table), one number (every entry), or entries `:J => [(:dark, :light) => v]`, `:V₀ => [:dark => v]`, a Dict or one Pair. Unlisted entries keep the current value; in a constructor keyword they keep the declared value, while an array or number replaces the declared value and its entry lines. Outside the macro an entry key must be a kind name: an integer would read as a 0-based kind number, not a matrix index, so `(1, 2) => v` is refused with a hint to give names.
- **Errors.** Typed `ArgumentError`s that name the table and the entry, with a fix: wrong size (with a hint when the medium's row and column is missing), missing entries (naming the medium), unknown kind names (listing the kinds of `@kinds`; with no kinds yet, "declare @kinds before @parameters"; in an `@extend` model, binding the name in the `@extend` line), kind classes or other declarations as an index, an entry given twice, (k₁, k₂) against (k₂, k₁) in a symmetric table (a conflict or a repeat), an asymmetric value in a symmetric table, both an array and entry lines.
- **Results.** `kind_names(x)` (model, compiled model, problem, integrator, solution) gives the kind names in number order; `kind_names(x, k)` names kind numbers, arrays and nested arrays. `sol[:kind]` still returns numbers. A categorical vector is documented through CategoricalArrays; no new dependency.
- **Frozen test edits.** `lib/PottsModels/test/acceptance/cell_reference_helpers_tests.jl`: the E2 fixtures and refusal cases are written as entry lines instead of `Pairs` (μ declared `[symmetric = false]`), with the same values and assertions; the header and two item titles say "named pairs". `cell_references_tests.jl`: the asymmetric positional μ gains `[symmetric = false]`.
- **Models.** GranerGlazier and AkeebInvasion (library and docs sources) write J by kind name; a test checks the problems equal those built from the old matrices.

## D-335 Field kernels fuse whenever fusion is legal; the fusion cost model is deleted (2026-11-23; user ruling "one path only for everything": no tuned constants or heuristic dual paths, and user rulings of 2026-11-23 on the measured cost and the resource limits; amends the cutover design's fusion rule, `docs/design/cutover/DESIGN.md` §5)

- **Rule.** `LatticeFields.Schedule.plan` adds each kernel, in step order, to the current launch group unless fusion is illegal: a different iteration space, a gated or reducing kernel, a read at an offset of a value written in the group, a write conflict, or the backend's kernel-argument budget. Every split is reported with its reason; a fusion is reported as `legal`.
- **Argument budget.** `Exec.kernel_argument_bytes(backend)` gives it by dispatch on the backend type: `nothing` on the CPU (no limit) and 4096 bytes on ROCm and Metal (package extensions `LatticeFieldsAMDGPUExt`, `LatticeFieldsMetalExt`); any other backend throws until it has a method. A launch's size is exact: `Exec.launch_argument_bytes` is the size of the whole argument tuple as KernelAbstractions passes it (the kernel function, the context, and the body with its wrapped closures such as the fused mask clamp, the arrays, the parameters and the geometry, each after `argconvert`, with padding). No margin constant. A device binding plans at the budget when it binds (`Schedule.bound_plan`): the sizes depend on the argument types it binds, so a Dual parameter tuple can split a group that fits with primal parameters. That plan is kept in the plan it was made from, once per argument types; a binding with no budget uses the plan as made. One kernel that is over the budget alone is not split (it cannot be). The plan sizes each candidate launch with its final static or dynamic ndrange: it plans again, with the kernels that run at more than one ndrange made dynamic, until that set no longer grows (a Cartesian launch is always static). A kernel that an earlier pass made dynamic but that runs at one ndrange in the final plan is measured as dynamic: its size is overestimated (a static context is no larger), so a launch may split early but is never over the budget. A fuse hook that changes a launch's arguments (the mask clamp) puts what it depends on, the group's sorted field ids, into the signature of the bound plan.
- **Budget sources.** No HIP or ROCm document states a kernel-argument limit; 4096 bytes is the limit CUDA documents before 12.1 (NVIDIA, "CUDA 12.1 supports large kernel parameters"), and the ROCm suites run launches at it. Metal's `setBytes` takes at most 4 KB per argument (Apple, `MTLComputeCommandEncoder`) and Metal.jl sets each argument on its own, so the whole-tuple count is conservative there; it is not verified on a device (no Mac). The hidden kernel arguments that the AMDGPU compiler appends are not counted. `launch_argument_bytes` uses the KernelAbstractions 0.9 internals `argconvert`, `launch_config` and `mkcontext`; the KernelAbstractions 0.10 item in the roadmap carries the port.
- **Opt-out.** `CompileOptions(; fuse = false)` splits every kernel, independent of the debug mode (which also turns fusion off); the split is reported with the reason `off`. The front ends take it as `LatticeDiscretization(…; fuse = false)` (LatticePDE, and Potts through its `discretization` keyword). It is the user's way out where fusion is slower. The plan caches of the front ends (field groups, implicit rows, problems and the ODE path) are keyed by the compile options, so a fused and a split plan never share an entry; the options depend on the backend (`float64_ok`, the declared intervals), so host and device bindings no longer share one.
- **Reports.** `field_report` prints the step plan that runs: on a device, the plan at the budget for the runtime's argument types, with its `limit` splits; on the ODE path, the plan of the right-hand side.
- **Deleted.** `schedule/cost.jl`: the η tables (`ETA_GENERATOR`, `ETA_REALISTIC`), `CostModel` with its bandwidth, working-set, flop and launch-cost constants, the `ka09_static` and `ka010` presets, `eta`, `bandwidth`, `Traffic`, `traffic`, `working_set` and `modeled_time`; the `cost` keyword of `plan`; the modeled times of `FusionDecision` and the report; the tests of the regime table and its negative controls (shared-reads rule, stream cap). Also the fixed limits that the cost model carried: `max_arrays = 32` (no hardware basis: it was the largest count the benchmarks measured), `48` bytes per array (replaced by the measured size) and the `max_live = 96` register prefilter (spills are accepted).
- **Measured cost (accepted).** On ROCm, programs the cost model split now run as one launch and are slower than split launches: independent fields at 4096², K = 8, +13 %; the masked smoother at 256³, K = 5, +10 %; restriction at 256³, K = 4, +4 %; the masked smoother at K = 3 and K = 4, +1 % and +3 % (all against the cost model's plan). Measurements before and after, CPU and ROCm: `~/lpwork/fuse-always/`.

## D-336 One test runner for every package, chosen by environment variables (2026-11-23; agent design, user approvals of 2026-11-23 for the argument exception and Kaimon's `run_tests`; amends D-157 (device variable) and D-232 item a)

- **One runner.** `test/runner/PottsTestRunner.jl` runs the items of every package: each `runtests.jl` calls `run_tests` with its test directory, and so do the warm session (`test/runner/session.jl`), CI and the gate scripts. It replaces `test/shared/rti.jl`, the root dispatcher, the five lib runners and `test/dev.jl`.
- **Groups.** Each package's `test_groups.toml` holds its groups and its settings: the `All` list, workers, worker threads, the time limit per item, the memory threshold and the log mode. The per-package worker defaults stay there (Potts 4 of 1 thread, CorePotts, LatticeFields and LatticePDE 3, MakiePotts 2, PottsModels 0). The runner checks every key. A package runner takes plain group names; the root also takes `<Package>_<group>`.
- **Variables.** `GROUP` and `POTTS_TEST_NAME`, `POTTS_TEST_TAGS`, `POTTS_TEST_QA`, `POTTS_TEST_WORKERS`, `POTTS_TEST_SHARD` (replaces `POTTSMODELS_SHARD`) and `POTTS_GPU` mean the same in every package; the keywords of `run_tests` override them. `POTTS_TEST_QA=false` drops the qa groups from `All`; a qa group named in `GROUP` always runs.
- **The one argument.** `runtests.jl` reads no other command-line input: its one argument, when given, is the item-name pattern, the same as `POTTS_TEST_NAME` (the form of `Pkg.test(; test_args)` and Kaimon's `run_tests`). Both set at once is an `ArgumentError`.
- **Device runs.** `POTTS_GPU` is the one device variable (amends D-157). `test/shared/device_only.jl` and `POTTS_DEVICE_ONLY` are removed (amends D-232 item a): device runs select items by tag. With `POTTS_GPU` set, the items that use the device run in the calling process after the others; the rest keep the package's workers.
- **Kaimon.** Kaimon's `run_tests` tool is a supported route. On the PC it starts Julia through `~/potts-queue/kaimon-julia.sh`, which waits for an A/B, a CI job or a gate, then runs on the gate cores in the 24G scope. Its counts cover the calling process only (at the root, the Potts items).
- **Check.** Dry listings of every group and shard before and after the change agree item for item; the full gate of 2026-11-23 before the review fixes passed on the PC (lanes PottsModels, Potts, Libs, GPU). After the review fixes and the merge of D-334, Libs passed in one gate and PottsModels (3 shards) and GPU in a second; Potts then failed only on two lines over 92 columns from the D-334 test update, and after the wrap the four affected items pass in a fresh run. `test/test_runner_tests.jl` tests the runner's group tables, qa rule, shards and name pattern.

## D-338 BigFloat does not run through kernels; it stays a host-side setup type (2026-11-24; user ruling ahead of KernelAbstractions 0.10, whose CPU backend (PoCL) cannot compile BigFloat; amends the number-type roles of the field compiler)

- **Rule.** Kernels take isbits numbers only: Float16, Float32, Float64, integers, Rationals of integers, and Duals of these floats. BigFloat stays usable on the host: parameter values and defaults (kept as given, then rounded once to the compute type), tables on the host, time spans, symbolic work and test oracles. There is no non-isbits fallback path (one path for everything).
- **LatticeFields.** `Exec.supports(backend, T)` is false for every non-isbits `T`, the host included. A `FieldProblem` whose element type is not isbits is refused on every backend with an `ArgumentError` that names the type. The BigFloat notes of the implicit solve's refusals no longer say "not supported yet".
- **LatticePDE.** `LatticeDiscretization(grid; T = BigFloat)` is refused at `discretize` ("not a state type"); the state types are Float16, Float32 and Float64. BigFloat parameter defaults and `remake` values are kept and rounded once to the compute type, as before.
- **CorePotts.** `initial_state` refuses a `cell`, `site` or `model` array whose element type is not isbits, with an `ArgumentError` that names the column (history buffers are not checked). Other isbits number types (Dual, Rational) keep the site-order sum on the host.
- **Tests and docs.** The BigFloat state runs (the LatticePDE "BigFloat reference", the LatticeFields generic float types, the BigFloat state table and default checks, the CorePotts BigFloat column sum) become refusal tests; the CorePotts site-order sum is checked with a Rational column instead, and the CorePotts refusal test is in `phases_tests.jl` ("state validation"). Docs list Float16, Float32 and Float64 as the state types.

## D-339 The checkerboard sweep on Metal is unverified: its converted-once arguments skip Metal's buffer residency (2026-11-26; user ruling on the review of the branch `lp/sweep-args`: record only, no code)

- **Finding.** The checkerboard sweep converts its run-constant launch arguments once (`_LaunchArgs`, `lib/CorePotts/src/launch_args.jl`), and a launch converts only its round values. Metal.jl declares a buffer resident for a launch (`MTL.use!` on the command encoder) only in `adapt_storage`, during the conversion at that launch (Metal 1.10.3, `src/compiler/execution.jl`). The sweep's state and context buffers are not converted at its launches, so no launch declares them.
- **Status.** Unverified. The sweep on Metal has not run since this change (no Mac compute since 2026-10-20). A sweep could read buffers that Metal has not made resident for the launch; whether this fails on Apple silicon is not known.
- **Likely fix.** A residency hook in a Metal extension of CorePotts: at each launch, declare the converted-once buffers on the encoder. Not built.
- **Check.** When a Mac is available, run the GPU group on Metal with `MTL_SHADER_VALIDATION=1`.
- **Other backends.** On ROCm, the launches skip AMDGPU's per-stream ownership in the same way. A reconversion (a `deepcopy`, or a step from another task) launches an empty kernel with the plain arguments first, which hands the buffers to the current task's stream (`_relaunch!`, 2454ba00). The CPU needs neither.

## D-342 Metal: every lifecycle stage uses the paired 32-bit form; unverified (2026-11-27; user ruling 1 on the roadmap review; clarifies D-253; amends D-157 and D-332's "Int64 moment scratch where `_atomic64`")

- **Rule.** On a backend without 64-bit atomic adds (Metal), every stage of the lifecycle pipeline uses the existing paired 32-bit form: `_paired(backend) = _FORCE_PAIRED[] || !_atomic64(backend)` (`lib/CorePotts/src/spatial.jl:282`) and Int32 planner counters (`M = _atomic64(backend) ? Int64 : Int32`, `lib/CorePotts/src/lifecycle_planner.jl:113`). Lifecycle models are not refused on Metal, and the old planner is not kept for Metal (one path).
- **Clarifies D-253.** Int64 values work on Metal. What Metal lacks is 64-bit atomic adds, which is what `_atomic64` names.
- **Status.** Unverified: no Mac compute since 2026-10-20. Today the pipeline refuses backends without 64-bit atomics (`_pipeline_slice`, 15523e40 on `lp/lc-pipeline`). The walk's Int64 partials need this form before the old planner is removed (`research/lifecycle/assembly-plan.md` §1, in the ecosystem tree).
- **Check.** Here, `_FORCE_PAIRED[]` runs the paired form on the CPU and ROCm, as the lockless sweep tests do (`lib/CorePotts/test/gpu_lockless_ir_tests.jl`). On a Mac, run the GPU group on Metal, lifecycle items included.

## D-343 The read layer is one path on the CPU; `:exact` is the default; `:snapshot` and `:live` are deferred (2026-11-27; user ruling 2 on the roadmap review; amends D-332 "Reads" and "Exactness", under the one-path ruling of 2026-11-23)

Amended by D-354 (2026-11-27): the device form of `:exact` is rounds only; until RL2 the device keeps the lockless path and refuses no term.

Amended by D-359 (2026-11-28): no cross-thread-count tests; determinism promised only for the same machine, thread count and device.

Amended by D-370 (2026-11-30): the CPU checkerboard has no conflict scan and no inline phase; every phase is one launch with live reads, so a CPU run repeats from its seed only on one thread, and the W0.6 cluster-root claim is removed.

- **One path on the CPU.** `CheckerboardCPM` on the CPU has no cost threshold. D-332's "On the CPU the scheduler may run any phase inline in key order instead, by cost" (`research/parallel-mechanisms.md` at 4acc25f8, lines 286-290) is withdrawn under the one-path ruling of 2026-11-23. `inline_max_blocks` (`lib/CorePotts/src/checkerboard.jl:482`) is removed; that is the approved item "One path: checkerboard inline cutoff".
- **Reproducibility (implemented 2026-11-27, branch `lp/cb-one-path`).** With the cutoff gone, every coloring phase on the CPU is one KernelAbstractions launch and defers its whole-cell searches (`Global` without a window, cell-scope `pieces`) to the serial pass, at any size and thread count; only a shared-cell phase runs inline and decides them in place. `threads` now sets only the number of workgroups (`false`: one; `true`: one per thread; `:auto`: one inside a threaded ensemble, else one per thread). (Amended below, 2026-11-27: fixed workgroups of `BLOCK_GROUP`, then `threads` removed.) A CPU run is reproducible from its seed at any thread count and with any `threads`, except for one class of models. `_phase_conflict!` claims a copy's own cells only. So in a model whose copy step reads a cluster total or adds non-integer values to one (compartments: `cluster_volume`, `cluster_surface`), or reads another cell's state through an index, two work items of one cluster can run at once at more than one thread. Measured 2026-11-27 at 4 threads: compartments whose nucleus sits in its own cytoplasm never diverged (48² to 1024²); at 48² with 8-wide cells every phase shares a cell and runs inline. Small compartments whose nucleus joins a cluster half the lattice away diverged in 4 of 4 runs at 1024² (6 MCS) and in none at 256² or below, where a phase's threads barely overlap. Such models are reproducible only with `threads = false` until the read layer claims the cluster root for the copy zone's cells (D-354). Stamping every cluster id here was rejected as the broad rule. The thread-count test records the exception as `@test_broken` (amended below: `@test_skip`). Before the change, inline and threaded runs differed for deferred-copy models: confirmed by a run on 2026-11-27 (L = 190, `region = 2`, an exact `Global` veto, `threads = false` against `true` at 4 threads: different states; a window-2 veto and no veto: equal). CPU results for deferred-copy models change where phases used to run inline. One acceptance test changes with it: the global-connectivity test compared the trajectory of a `Global` veto without window against a window covering the lattice on `CheckerboardCPM`, and the two now differ (the first decides its copies after each phase, the second in place). It now checks the equality on `SequentialCPM`, where both rules decide in place. On the checkerboard it checks the covering window by properties: no copy refused for want of window, the pieces of A never increase, and A gains or loses sites.
- **Amended 2026-11-27 (user ruling "Fixed workgroup size").** A coloring phase now launches over its blocks in linear order, in workgroups of a fixed 256 blocks (`BLOCK_GROUP`), on the CPU and on devices alike. This replaces one workgroup per thread on the CPU and the backend's choice on a device. On the CPU, `threads = false`, and `:auto` inside a threaded ensemble, still run a phase as one workgroup. The ruling asked for a constant that gives the small 2D gate grids (63 to 144 blocks per phase) one to three workgroups. 64 was tried first. Its timing run (pueue 1869) overlapped other test runs and is discarded; in it, 64 looked slower than one workgroup per thread at 4 and 8 threads. With 256, those grids launch one workgroup, which KernelAbstractions runs on the calling task, and larger grids still split over the threads. The kernel decodes the linear block index with one `divrem` per axis but the last: about 1.2 ns per block, against 3.7 ns for a `div` and a `rem` per axis (microbenchmark, 12 × 7 blocks). The thread-count test moves from L = 190 (121 blocks, one workgroup) to L = 400 (625 blocks, three workgroups), so that its 4-thread run still splits phases over tasks. The review fixes (8fe86681) then moved it to L = 800 with `region = 2` (2500 blocks, ten workgroups); the other threaded-phase checks stay on 400² with `region = 2`. Measured 2026-11-27 (pueue 1871, nothing else running: `CheckerboardCPM()`, ns/site of a warm MCS, candidate b8547089 over base 4acc25f8, 1, 4 and 8 threads on CPUs 12-15 and 28-31, three interleaved rounds; `~/lpwork/cb-one-path/threads/` on the PC). Akeeb 99×60: 2.14, 2.15, 2.13. OpenVT monolayer: 2.21, 2.25, 2.24. Wortel Act: 2.04, 2.05, 2.04. OpenVT reference: 1.32, 1.32, 1.30. Graner–Glazier 72²: 1.24, 1.24, 1.23. Merks: 1.01, 1.03, 1.03. Graner–Glazier 40³: 1.00, 1.00, 0.98. Graner–Glazier 576² 2D: 1.00, 1.00, 1.01. With one workgroup per thread (pueue 1867) the small grids grew worse with threads (Akeeb 2.04, 2.84, 3.27; OpenVT monolayer 2.17, 2.93, 3.65; OpenVT reference 1.34, 1.98, 1.78); with 256 they cost the same at every thread count. The user accepts the residual cost on the small 2D grids (the launch and the conflict scan, 1.2 to 2.2 times the base) as the price of one path. Re-check it after the KernelAbstractions 0.10 upgrade, which may cut the CPU launch cost.
- **Amended 2026-11-27 (user ruling 2026-11-27: `threads` removed).** `CheckerboardCPM` has no `threads` keyword; no alias, no deprecation. Every phase launches in workgroups of `BLOCK_GROUP` blocks on every backend; on the CPU, KernelAbstractions runs a single workgroup on the calling task and spreads more over at most one task per thread. D-273's CPU rule (a trajectory of a threaded ensemble runs its phases inline, `IN_THREADED_ENSEMBLE`) is gone: the phase workgroups of each trajectory nest inside its task. The exception models (cluster totals, cross-cell reads) are reproducible only on one Julia thread until the read layer (D-354). Tests that pinned `threads = false` for reproducibility now rely on cell-local models or on lattices of at most 256 blocks per phase; the thread-count test compares a 1-thread and a 4-thread process. The manual's claim of a 3.3–3.7× speed-up at 4 threads on 576² and larger is withdrawn: 2D Graner–Glazier 576² runs at 34–35 ns/site at 1, 4 and 8 threads (pueue 1871), and Merks (105 → 46 ns/site at 4 threads) runs its 144-block phases on one task, so its gain comes from the rest of the step. Measured 2026-11-27 (pueue 1874, nothing else in the queue; 8 trajectories of `CheckerboardCPM()` under `EnsembleThreads()` at `-t 8` on CPUs 12-15 and 28-31; ensemble wall time per MCS and site of one trajectory, median of 7 solves, median of 3 interleaved rounds; before a1584089, after the removal; `~/lpwork/cb-one-path/ensemble/` on the PC). OpenVT monolayer (144 blocks): 55.0 → 55.7 ns. Akeeb 99×60 (84 blocks): 80.4 → 80.6 ns. Graner–Glazier 576² 2D (5184 blocks, 20 MCS): 47.7 → 47.3 ns. All within 1.5 %: nesting costs nothing measurable here.
- **Amended 2026-11-27 (ROCm cost accepted by the user, 2026-11-27).** The ROCm A/B of the fixed workgroup (pueue 1873, a1584089 against 4acc25f8; paired ratios, candidate over base): Wortel Act 100 1.043, Graner–Glazier 72² 1.025, Akeeb 1.012, OpenVT monolayer 100 0.921, the other cases within ±1 %. The verdict was UNREADABLE only because the noisy Merks 2006 control shrank the margin to 1.012. The user accepts the cost and the merge. Likely cause (reviewer): at the base, the backend's occupancy-based workgroup size split a small phase over 2-3 compute units, while the fixed 256 puts it on one. To be revisited at the KernelAbstractions 0.10 merge, where the ROADMAP row tries `nothing` (the workgroup size the backend picks) against the constant on every backend. The thread-count test records the cluster race with `@test_skip` rather than `@test_broken`: whether the race shows depends on the machine's load, and an unexpected pass would fail the suite.
- **Amended 2026-11-28 (W0.6, branch `lp/cb-cluster-roots`): cluster roots are claimed, so reads of cluster totals are exact on the CPU.** Amended by D-359 (2026-11-28): no cross-thread-count tests; determinism promised only for the same machine, thread count and device. The compiler sets `Footprint(; cluster_roots = true)` from its own facts: the model has a `clusters(k)` term (`cluster_terms`), a copy-time expression names `cluster_volume` or `cluster_surface` (the cell, contact and site terms, drives, constraints, on-copy right sides and the `@sweep` temperature; the temperature skips the name check and can read them in its cell scope, so a refusal elsewhere is not enough), or its commit adds non-integer values to `cluster_surface` (`uses_cluster_surface`). The Int32 adds of `commit_cluster_volume!` commute and leave it off, so Fortuna is not flagged (D-354). With the flag on, `_phase_conflict!` also stamps the cluster root of every cell within `radius(proposal)` of the sub-region (a second stamp array, CPU only). Two blocks that can change one cluster's totals then make the phase run inline. The serial list holds one segment per block (`cld(nbox, switches)` slots each, a fill count per block, the atomic total kept), and the serial pass walks the blocks in linear order and each block's copies in draw order, on every backend; no sort and no allocation per call (the first build sorted the host list by (block, draw) with an O(n²) insertion sort). A fast unit test of `_phase_conflict!` checks the root stamps on hand-built layouts (split clusters, same-block clusters, the copy-zone reach) and on 200 random layouts against a direct oracle; with the flag off the same split cluster runs no phase inline (the negative control). The thread-count tests are removed (D-359). Evidence, recorded and not a test (2026-11-28, fresh processes through the shim; 1024², small compartments whose nucleus joins a cluster half the lattice away, 6 MCS): at 4 threads, 10 runs with the flag on all equaled the 1-thread state, and 10 runs with the flag off all differed from it (4 distinct states). The generated code is byte-identical to the base for Graner–Glazier, Wortel Act, Fortuna and compartments, with equal fingerprints. The benchmark gate gains `compartments_100` and `fortuna_80`. The CPU A/B of the claim (pueue 1877, ecc81a0c against 399d56c3, single-threaded, 16 rounds; paired ratios, candidate over base) passed: compartments_100 checkerboard 1.0019 [0.9757, 1.0157], sequential 0.9967; fortuna_80 checkerboard 1.0006, sequential 1.0058; pass margin 1.0216 (largest control deviation 0.0284). The per-block segments get their own A/B. A copy step that reads another cell's state through an index is not claimed yet: at more than one thread two items can race there until the read layer.
- **Default.** `reads = :exact` is the default for every model. It changes CPU results for every model (`research/parallel-mechanisms.md` at 4acc25f8, lines 293-294), and the user accepts this. A fresh A/B against today's path checks it before it becomes the default.
- **Deferred.** `:snapshot` and `:live` are not built until a measurement needs them. This amends D-332's "built generically in codegen and CorePotts for every model with extra read sets" and the tier 2 runs per deferred policy.
- **Device.** D-332 Q3 (the device default, by measurement) stays open. It is decided when the device form of `:exact` is measured.

## D-344 A cell retired into a reference that divides in the same MCS joins first, through an order-free moment pre-stage (2026-11-27; user ruling 3 on the roadmap review; amends D-332 P1)

- **Rule.** When `@retire … sites => ref` and a division of `ref` fall in the same MCS, D-332 P1 stands: the sites join `ref` first, then `ref` divides. The division of `ref` is not deferred.
- **How.** An order-free pre-stage runs before the division plane is computed. It sums the retiring cells' integer moments into `ref` and adds their sites to `ref`'s region. The plane then uses the joined moments.
- **Why a stage.** The pipeline's site walk takes its deltas from the unmodified lattice in two passes (`research/lifecycle/design.md` §7 ruling 6). Without the pre-stage, the plane of `ref` would not see the incoming sites. The proposal to defer the division of `ref` by one round was declined.

## D-345 `@create` takes sites from any owner not in an event, in its own round (2026-11-27; user ruling 4 on the roadmap review; amends D-332 P1)

- **Sources.** A `@create` may take sites from any owner that is not in an event in that MCS. The P1 precedence table did not cover owners outside events; this settles it.
- **Order.** Creation runs in its own round, after retire and divide, as P1's order requires.
- **Donors.** A donor cell loses the volume it gives up. Its targets are unchanged.
- **Scope.** Only Bauer 2009 (spec 05) needs a true `@create`: the new cell paints over the fluid and matrix collectives (`docs/design/research/model-specs/sketches/05_bauer2009_ecm.md`, about lines 233-241). In specs 06, 07, 08 and 11, "@create for division" means `@divide`, which exists.

## D-346 Item 11 (Jafari Nivlouei 2021): reproduction assumptions from reverse engineering; no G6 (2026-11-27; user ruling 5 on the roadmap review, then the user's adoption of the findings the same day; closes D-332 Q4)

- **Reverse engineering first.** The integrin mapping (spec 11:126-131), the contact-inhibition rule (spec 11:141) and the units of β (spec 11:456) were resolved before any code, from the paper's text and tables, without simulations or author contact. Findings: `~/lpwork/item11-re/README.md` on the PC, outside the repo. The model descends from the CompuCell3D VascularTumor demo and Shirinifard et al. 2009 (ref [8] of the paper), CONFIRMED by matching values (1 MCS = 1 min, about 32 voxels per cell, the J values, S_n, S0).
- **Adopted assumptions.** The user adopted the INFERRED-strong readings as documented reproduction assumptions:
  - The integrin and contact fractions are CC3D first-order pixel-pair counts over cell area. The existing count trackers compute them (`count(pred for _ in contacts(rel))`, `docs/src/manual/updates.md:76-85`); G6 is not needed.
  - Cadherin comes from cell-cell contact over area directly, not from `1 - ecm`.
  - β is a per-voxel uptake cap per MCS, β × 60 / 32: β_P ≈ 0.097 and β_Q ≈ 0.045 from Table 2. Table 4 prints β_Q = β_P / 2; Table 2 is used and the discrepancy is noted. Concentrations are in the demo's units (INFERRED-weak).
- **Needs.** Item 11 needs only G1a and those trackers. It no longer depends on G6 or the read layer.
- **D-332 Q4 closed.** Q4 asked whether the paper's neighbor loops run at copy time. They do not: the fractions are trackers read before the sweep.
- **Screens at build time.** UNRESOLVED points are settled by simulation screens when the model is built, and documented: how interior cells survive ITG-off apoptosis (two readings), the Wnt form, the derivation of T_RTK, the J neighbor order (4 or 5), and the effective D and substeps.
- **Uptake.** Uptake is per site (spec 11 §G6, line 412). The sketch's `per = :cell` is corrected to match.

## D-347 The Fortuna 14a and 14b FULL runs wait until the lifecycle pipeline is finished (2026-11-27; user ruling 6 on the roadmap review, revised the same day: "lets skip it in favor of getting lifecycle and features done first")

Amended by D-353: the runs now wait for every planned feature, not only the lifecycle pipeline; the cost figures below are a projection, not a measured run.

- **Rule.** The 14a and 14b FULL runs come only after the lifecycle pipeline is completely finished, `@convert` moved into it included. They then run at that commit, recording the commit and the Manifest with the data. The runner records the commit, a dirty flag and the Manifest's sha256 per job, and refuses a dirty tree. It uses `SequentialCPM` (`lib/PottsModels/reproductions/data/14/run_full.jl:629`; protocol at `protocol.jl:328`, `:440-443`; record at `record.jl:223`).
- **Stage 1, informational (2026-11-27 at e25bdf59).** The tier check passed with c = 0.1, all 13 checks; the mean displacement was 20.56 against a bound of 20, a thin margin. A 14b trial ran end to end. Both are redone at the later commit.
- **Cost.** The runner's own estimate (19.4 h for 14a) is 4-5 times too low, because the runs are memory-bandwidth bound. Measured under contention on 24 threads (CPUs 0-11, 16-27): 14a takes 3.2-4.2 days and 14b 1.8-2.3 days. SMT adds nothing. Peak memory is about 18 GiB with no saveat. Evidence and wrappers: `~/lpwork/full-14/` on the PC, outside the repo.
- **Machine time.** A separate pueue group `full14`. No full gates during the run (OOM risk next to the 55G gate slice). The run pauses around each A/B. Both stages are resumable.

## D-353 The Fortuna FULL runs wait until every planned feature lands (2026-11-27; user ruling; amends D-347)

- **Rule.** The 14a and 14b FULL runs and their reproduction page start only after every
  feature item of the live plan has merged: Wave 0 (W0.1-W0.5), the lifecycle pipeline and
  G1a (Wave 1), Wave 2 (W2.1-W2.3), Wave 3 (W3.1, W3.2), and Waves 4 and 5 (RL0-RL3, W5.3).
  Model builds of other paper models and the items off the critical path (G1d, ergonomics,
  the one-path rows) do not hold them. The runs then use that commit, as D-347 says.
- **Correction to D-347's cost.** 14a has never run. The 3.2-4.2 days for 14a and 1.8-2.3
  days for 14b are projections from a per-copy-attempt time measured with 24 runs at once
  (`~/lpwork/full-14/contention.jl` on the PC), not observed wall times.
- **Roadmap.** The runs move from Wave 1 (W1.11) to their own step after Wave 5 (W6.1).

## D-348 Kind-scoped component state stays dormant across `@transition` (2026-11-27; user ruling 7 on the roadmap review; part of gap G1a)

- **Rule.** While a cell is in a kind without a kind-scoped component, the component's state stays in the cell's columns and is not integrated. When the cell returns to a kind with the component, the state continues from the stored values, unless the `@transition` sets them.

## D-349 The roadmap is a plan by model outcome; G1 is split into four items (2026-11-27; user ruling 8 on the roadmap review, approved with changes; the user reviews the diff before it merges)

- **Structure.** The live part of ROADMAP.md is organized by model outcome, with a definition of a shipped model. Each item has a state from a fixed ladder, a verification stamp, what it unlocks and needs, its rulings (open ones listed), a "done when" line and a size with its main risk. ROADMAP holds state, DECISIONS the reasons, design notes the method. An item is one branch, one review and at most one A/B; the lifecycle pipeline is a named exception (several reviews on one branch, one A/B).
- **G1 split.** G1a: `@transition` and `@retire` to the medium. G1b: `@retire … sites => ref`, retirement chains and collective targets. G1c: `@create`. G1d: `@discrete_events` and `@terminate`. G1d is off every model's critical path, because callbacks cover the models' needs (`~/lpwork/models-gap/audit.md:100-104`, `:151-155` on the PC), but it stays in the plan.
- **Rulings get ids.** The lifecycle pipeline rulings of 2026-11-22, 2026-11-24, 2026-11-25 and 2026-11-26 are D-350, D-351 and D-352.
- **Parked ids.** D-333 and D-337 exist only on the parked branches `lp/lc-eff` and `lp/lc-event`. They are cited as such and are not copied here.
- **Superseded item.** "Multi-workgroup plan scans" (from D-337 "Not done") is closed: the pipeline's allocation is multi-workgroup by requirement (`research/lifecycle/design.md` §1, §4.1).

## D-350 The division log is the full device log, after a lifecycle efficiency pass (2026-11-22 user ruling, recorded 2026-11-27; P6.13)

- **Rule.** Divisions go to an append-only device log, not a parent column. Records are `(mcs, parent serial, daughter serial)`, written at the serials' block offset with no extra atomic. The log drains only at existing host reads (saves, run end, near full). Overflow is counted in the statistics and flagged in the status word. `lineage(sol)` reads it; there is no `mother` variable and no dense save. Checkpoints and `remake` carry the log offset. The log is designed to extend to removals, transitions, `@convert` and discrete events.
- **Precondition.** A lifecycle efficiency pass, with budgets set before the log lands and checked after. A quiet MCS stays at 0 syncs and 0 transfers.
- **Now.** The efficiency pass is the lifecycle pipeline (D-351), not the parked branches `lp/lc-eff` and `lp/lc-event`. The log is built on the pipeline after the old planner is removed.

## D-351 The lifecycle becomes one staged pipeline (2026-11-24 user rulings, recorded 2026-11-27; `research/lifecycle/design.md` §1, §6 and §7 rulings 1-13; amends D-332 "One lifecycle planner")

- **Parked.** `lp/lc-eff` (D-333) and `lp/lc-event` (D-337) are parked: not merged and not held for an A/B. The work restarts as a staged pipeline on `lp/lc-pipeline`.
- **Requirements.** Any workload, from 10 cells on 64² to 10⁶ cells on 8192² or 256³. Multi-workgroup cooperation; no single-workgroup planner. Daughter ids, serials and site assignment do not depend on scheduling. One path on every backend, the CPU through KernelAbstractions included, with no size cutoffs or twins; backend probes are allowed. One pipeline for division, removal, transition, `@convert` and model hooks. A kind changes only through the lifecycle. Slots freed in a round are reusable from the next round. Fragment labeling only when a rule asks for it.
- **Rulings 1-13.** Site visits by load-balanced boxes. `@convert` is a per-site rule over its source cells' sites. No host hooks in the lifecycle; FBCA's host operator gets the event list at its own sync. The cost bars of design §3. GPU runs repeat ids, serials, site assignment and integer trackers, not whole runs bitwise; CPU runs repeat bitwise. Two-pass site walk with deltas from the unmodified lattice. Zero-daughter events always proceed. Free slots recomputed each checked step without atomics. `@unroll 16` in the count. The daughter kind is set before the walk (`kind => expr` in `@divide`). A probed walk grid. One neighbor primitive (`fold_neighbors`). Revised cost bars.
- **Order.** One A/B against the `monorepo` lifecycle, then the old planner is removed.
- **Amends D-332.** The one planner is this pipeline. D-332's "host hooks as a stage after the planner" is replaced by ruling 3 (no host hooks in the lifecycle).

## D-352 Lifecycle assembly rulings (2026-11-25 and 2026-11-26 user rulings, recorded 2026-11-27; `research/lifecycle/design.md` §7 rulings 14-18 and `assembly-plan.md`)

- **14, assembly.** `@convert` slots are speculative; an unused slot stays free and leaves a serial gap. `rebuild!` is removed; site sums and minima become declared trackers updated by the walk; a custom `remake_frozen` becomes a per-site device predicate. A transitioning division at capacity still transitions. Clusters re-root by a gated pass over all slots, a named exception to the no-O(C) bar.
- **15, boxes.** Variant C: no box state in the sweep; one launch on event rounds gives the exact boxes of the event cells, fused into the regions stage. The end-to-end slice comes first, with an early small-model A/B. Two spin-offs became their own items and merged: the minimum image without a 64-bit division (450a8189) and the sweep's launch arguments converted once (8655cdb2).
- **16, quiet cost.** Every stage's launch arguments are converted once. All stages are enqueued and gated on the device, with no sync. The target is a quiet overhead of at most 5% of a small-model MCS. Sizes, scan and offsets fold into one launch after the box pass: nine launches per round. No static ndrange in the lifecycle.
- **17, last-workgroup fusion.** Not adopted (gain within noise). The quiet-overhead miss is accepted for now: about 7.5-10% of a small ROCm MCS against 5%, to be re-measured.
- **18, CPU count grain.** One count kernel. The backend probe of the CPU task count is deferred (amended the same day). The about 4 µs quiet gap per MCS at 4 CPU threads is a known miss, re-measured after the move to KernelAbstractions 0.10.

## D-354 The read layer's design rulings (2026-11-27; user rulings; amends D-332)

Amended 2026-11-28 (D-343, W0.6): RL-Q2's narrow cluster-root rule is built into today's CPU
conflict scan ahead of RL1 (`Footprint(; cluster_roots)`, set from the compiler's cluster facts;
a root stamp for each cell of the copy zone). The serial list keeps one segment per block, so
the serial pass runs in (block, draw) order on every backend. The device has no conflict scan
yet. Amended by D-359 (2026-11-28): no cross-thread-count tests; determinism promised only for
the same machine, thread count and device.

Design record: `research/parallel-mechanisms.md` §5, settled list in §5.14.

- **No `reads` keyword (RL-Q1).** `CheckerboardCPM` has one exact path; the accessor has
  no policy type parameter (§5.8).
- **Cluster roots, the narrow rule (RL-Q2; amends D-332 "Read sets").** A cluster root
  joins W only if a copy-time term reads it or the commit adds non-integer floats to it,
  and only for the roots of the copy zone's cells. Fortuna gets no extra conflicts (§5.2).
- **R from the copy zone (RL-Q3).** Built so in RL1; W stays the box (§5.2).
- **Key-mix law (RL-Q4).** For n ≤ 4, enumerate the mixer's round-function space (4^r
  choices), test that seeds map uniformly to round keys, and report which of the n! orders
  it reaches; it fits every gate; no 2^32 seed enumeration (§5.11).
- **Rounds only (RL-Q5).** The device rebuilds W and R every round and reads the count
  after every round. A round budget is at most a later optimization that needs its own
  measurements and the user's approval (§5.6).
- **Tier 2 scope (RL-Q6).** The conflict-phase statistic, against RL1's parent (the commit
  after the checkerboard one-path change); cluster-term models count as models with extra
  read sets (§5.14).
  *Amended by D-359 (2026-11-28): no equality run against RL1's parent.*
- **The device until RL2 (RL-Q7).** "keep lockless and just use the best one path solution
  to accept angle terms, even if they dont read perfect" (user). The device keeps the
  lockless path and refuses no term: angle terms, link energies, D-330 drive reads and
  cluster terms run close-to-exact, with the read error stated in the docstring (§5.6).
- **Hastings with `skip_interior` everywhere (RL-Q8; amends D-332 "Hastings ratio", closes
  Q5).** Allowed on `CheckerboardCPM` too; the uniform target within a sub-region keeps the
  D-332 ratio valid (§5.10).
- **From the review, not a user ruling.** The serial pass sorts deferred copies by (key,
  attempt), and the reference of a phase is its items in key order, then its deferred
  copies in key order (§5.3, §5.5).

## D-355 Lags of a new cell start fresh; daughters do not inherit (2026-11-27; user ruling; W0.3)

- **Ruling.** A cell made during the run (a division daughter, a `@convert` cell, a reused
  slot) starts its own history. The mother keeps hers. This settles R12's "ring buffers
  follow division" as fresh history, not inheritance.
- **Semantics.** Until a new cell's first MCS boundary, its lags read its current value
  (the read compares the ring's birth stamp with the slot's generation, so it holds under
  any `@schedule`). At that boundary the push fills the cell's ring with its value, so
  later lags that reach back past it read that value.
- **Windowed means.** `window_mean(x, n)` is `(x + Pre(x, 1) + … + Pre(x, n - 1)) / n`
  over MCS (whatever the writer's cadence), always over `n` values; a partial window is
  gated by the model (14c: `ifelse(mcs < 100, φ_F, window_mean(f, 100))`).
- **Operands.** A lag's operand reads site, field, cell and model variables, parameters
  and constants only; every other read (built-ins, edge variables, references,
  `integral(…)`, folds, random draws) is refused with a typed error.

## D-358 Proposal laws: `UnlikeNeighbor`, `MetropolisHastings` and `attempts` (2026-11-28; implementer, under D-052, D-332 and D-354; amends D-332 "Hastings ratio" and the n/n′ factor of `parallel-mechanisms.md` §5.10)

- **API.** `UnlikeNeighbor(rel)` is a proposal law: the source is uniform among the
  mobile, on-lattice neighbors of the target in `rel` that another cell owns; with none,
  the attempt is null and still counts. It goes wherever a proposal relation goes:
  `PottsProblem(…; proposal)`, `SequentialCPM(; proposal)`, `CheckerboardCPM(; proposal)`
  and `@relations proposal = UnlikeNeighbor(Moore(1))`. `MetropolisHastings(; offset = 0)`
  is an acceptance law, an algorithm choice only (D-052):
  `SequentialCPM(; acceptance = MetropolisHastings())`; `@sweep MetropolisHastings(…)` is
  an `ArgumentError`. `CPMFunction(…; attempts = k)` and `@sweep Metropolis(; attempts = k)`
  make `k` copy attempts per mobile site in the sweep of each MCS: `k · N` attempts in one
  sweep phase (`stats.attempts` counts them), `k` an integer of at least 1. Time advances
  one MCS and the other phases (fields, updates, components, lifecycle, saving) run once,
  so this differs from `k` steps, which run them `k` times and advance `k` MCS. The sweep
  alone has the law of `k` plain sweeps. `@schedule repeat(n, sweep(fraction = 1//n))` is
  the reverse: it splits the `N` attempts of one MCS into `n` passes with other phases
  between them, and keeps the count.
  The default is unchanged: uniform proposal, plain Metropolis, `attempts = 1`.
- **One path.** The law is a type-level key of the sweep context (`#law`), absent for the
  uniform draw, so the default context type and code are unchanged. `_source_dir` draws the
  source and `_accept` passes the ratio to `MetropolisHastings`; `SequentialCPM`,
  `skip_interior` and the checkerboard kernel (CPU and device) all call them. The
  checkerboard's phase count is `parts^d · switches · k`.
- **Ratio.** R = q(reverse)/q(forward) at the target: n_a/n_b for the uniform law and
  n_a(m − n_a)/(n_b(m − n_b)) for `UnlikeNeighbor` (m the mobile on-lattice neighbors,
  n_a and n_b those of the old and new owner). This is D-332's (n_a/u′)/(n_b/u). R = 0
  when n_a = 0. At T ≤ 0 the acceptance is (ΔH < offset and R > 0) or (ΔH = offset with
  probability min(R, 1)/2), which is Metropolis's limit when R = 1.
- **Correction to §5.10 (amends D-332 "Hastings ratio").** `skip_interior` needs no n/n′
  factor. It counts the skipped picks exactly, so its law per MCS is that of the all-site
  chain, whose targets are uniform over all mobile sites; the D-332 ratio is then exact.
  Exact kernel of the 4 × 4 periodic VonNeumann(1) torus (2 cells, J = 1, λ = 0.5,
  V0 = (12, 4), T = 2, 50 MCS from one start, all 2^16 states), joint law of
  (V1, |B|) against Boltzmann in total variation: `UnlikeNeighbor` with the D-332 ratio
  7.0e-12, the uniform law with n_a/n_b 9.0e-9, the D-332 ratio times n/n′ 0.060 (E|B|
  12.20 against 12.49), plain Metropolis 0.22. On the checkerboard the target is uniform
  in the sub-region, which cancels (D-354); there is no `skip_interior` keyword there
  (D-271), and `UnlikeNeighbor`'s null attempt plays its part.
- **D-052's measured deviation of plain Metropolis.** On the complete graph (3 × 3
  periodic Moore(1): each site neighbors the other 8; 3 cells of kinds 1, 2, 1, no medium,
  J = [0 1 1; 1 1 2; 1 2 1], λ = 1, V0 = 3, T = 4, no cell may vanish), the volume vector
  is a 28-state lumpable chain. Its exact stationary law against Boltzmann, in total
  variation: plain Metropolis 0.327 (uniform law) and 0.198 (`UnlikeNeighbor`);
  `MetropolisHastings` below 1e-10 for both.
- **Tests (`lib/CorePotts/test/proposal_laws_tests.jl`).** Exact finite-time kinetics with
  `UnlikeNeighbor` under Metropolis and Hastings on `SequentialCPM`, `skip_interior` and
  `CheckerboardCPM`, on Closed 3 × 2, Periodic 3 × 3 and Closed 3 × 3 with a frozen site
  (oracle_core.jl gains the law and frozen sites); Boltzmann reached by the Hastings
  chains on the complete graph (both laws, both algorithms) and on the torus
  (`skip_interior`, sequential, checkerboard); the negative control (plain Metropolis
  misses Boltzmann, and matches its own exact stationary law); `attempts`: counts on every
  sweep, one MCS of `attempts = 2` equal in law to two MCS (sequential, lumped chain;
  checkerboard, transition oracle) with power against one MCS; a ROCm item on the
  complete graph. All use 40 000 separately seeded runs and χ² z < 4.5 (z > 4.5 for the
  controls).
- **Open.** A `source` predicate on the law (only other cells, or only some kinds) is not
  built. The foam reproduction (DV1) still uses the uniform law; switching it is a model
  change with a re-run.

## D-359 Determinism by design, not by test; one cluster-root flag per model (2026-11-28; user rulings; amends D-343, D-354)

Amended by D-370 (2026-11-30): a CPU checkerboard run on more than one thread no longer repeats from its seed; the promise holds for one thread. The cluster-root flag and the unit tests of the conflict logic are removed with the scan.

- **Determinism.** A run is promised to repeat bit for bit from its seed only on the same
  machine, thread count and device. Stronger equality across thread counts or machines
  costs too much speed to promise. User: "even that should be by design and not be tested,
  since extensive bit by bit reproducibility testing typically eats up CI time".
- **Tests.** No test compares runs bit for bit across thread counts or commits. D-343's
  1- vs 4-thread test and W0.6's 1024² cluster test are removed. Correctness tests stay:
  oracles, statistical kinetics checks (tier 2), and unit tests of the conflict logic.
- **Docs.** "Reproducible from its seed at any thread count" becomes "on the same machine,
  thread count and device". The fixed block grid of D-343 stays, so the CPU still gives the
  same result at any thread count, but that is a design property, not a promise.
- **RL-Q6 equality run dropped (amends D-354).** RL1 gets no trajectory comparison with its
  parent commit. RL0 Q7 (deferred copies in that run) is dropped with it.
- **Cluster-root flag scope (RL0 Q6).** One flag per model: one cluster term of one kind
  puts the root of every copy-zone cell in W. The narrower per-kind form is not built.
- **Precedent.** No surveyed framework (CompuCell3D, Morpheus, Artistoo and Sultan's
  GPU CPM) tests parallel against serial runs bit for bit; they compare statistics.

## D-363 CPU checkerboard: read sets join the shared-cell check (RL1 parked) (2026-11-28; user ruling; implementer under D-332, D-354 and D-359; amends D-329 "Solvers" and D-332 "Exactness")

Amended by D-370 (2026-11-30): the shared-cell check is removed; the read sets no longer decide anything on the CPU (the compiler still emits them), and copy-time reads of other cells are live on every backend.

- **Ruling.** RL1, the priority rounds of branch `lp/rl1`, is parked and will not be
  merged. Instead, the existing shared-cell check of `CheckerboardCPM` on the CPU
  (`_phase_conflict!`) also covers the read sets of the copy step: a phase where a work
  item's read set meets a cell that another item can change runs inline, one item after
  another in block order, as a shared-cell phase already does. Every other phase is one
  launch, as before. So every copy-time read, and the energy change of every copy, is
  exact on the CPU.
- **Why.** RL1 was exact without inline phases, but its per-item bookkeeping (a mark and a
  check per item and round, each folding the box) costs several times one copy attempt.
  Measured on the PC, 2D Graner–Glazier 576², ns per site and MCS: 215, 88 and 47 at 1, 4
  and 8 threads, against 32.5 for the inline check at any thread count. Wortel Act: 44.7
  ms per MCS against 3.3 ms. Fortuna took about 407 rounds per phase, near serial.
- **Read sets, from RL1.** The compiler emits `CPMFunction.reads(st, p, c, ctx, visit,
  acc) -> acc`: the link partners of edge energies, the chain neighbors two links deep of
  angle terms, and every referent that the copy step reads (D-330 drive reads, cell
  references), recorded while the copy-step code is generated. A model without such reads
  gets `reads = nothing`, as all ten gate models do.
- **Values that reach a cell index (review 2026-11-28; whole-model rule).** A referent is
  evaluated for each copy-zone cell before the phase, so it is exact only if every later
  attempt of the phase names a cell that the read sets visit. The rule covers the whole
  copy step (drives, constraints, energies and on-copy updates) and every variable, numeric
  or reference. The variables whose values reach a cell index are those a referent reads
  (through `root`, a dereference, a chain or relationship query, or `x[e]` with `e` a
  number, a numeric value or a cluster), together with those their written values read.
  `x[e]` reads plainly only when `e` is `old`, `new`, 0, another cell-sorted index
  (`owner[s]`, `neighbor_owner`, `a` and `b` of an edge, `pivot` of an angle, `id`, a
  bound cell) or an `ifelse` whose branches are only those; any other index reads as
  stored at slot `root(e)`. That read records the referent and keeps the plain read's
  value: a dead cell's stored value, not the medium's (amended after review 2026-11-29;
  the first version read a dead cell as 0). A number names a cell only when it is a whole
  number in `0:typemax(Int32)`; any other value (2.5, -1, NaN, Inf, 3e9) names no cell
  and reads as the medium, in `root`, in `x[e]` and in chain and relationship queries, so
  the copy step never throws on it. Every `@on_copy` value written to such a variable is
  a referent too: for `partner[new] ~ other[old]`, the cell that `other[c]` names joins
  the read set of every cell c. A one-level value (`partner[old]`, `other[old]`,
  `idx[old]`, `next(chain, old)`) evaluated at a written cell gives a value that is again a
  recorded referent's at a copy-zone cell, so the read sets cover every chain of such
  writes. The read set is every
  cell when a referent or such a written value reads:
  - a written variable other than as its own value, through `ifelse` branches and an
    `Int32` conversion: in an index, a condition, arithmetic or a query (`next(chain,
    partner[old])` and `partner[partner[old]]` written, `volume[partner[partner[new]]]`
    read after `partner[new] ~ other[old]`, `idx[new] ~ idx[old] + 1` read as
    `root(idx[new])`, directly or through `partner[new] ~ root(idx[new])`);
  - a column that the copies change (volume, surface, moments, Euler numbers, pieces,
    cluster totals, contact counts), anywhere, a condition included, since a read set
    visits only the branch taken before the phase (`root(volume[new])`,
    `ifelse(volume[new] > 9, partner[new], other[new])`), or the ownership;
  - a dereference whose referent can die in the phase, unless the dereference is the
    referent's value and a dead referent reads as 0 (no cell).

  Kinds, births, clusters, generations, link stores and unwritten cell variables do not
  change in a copy, so they may appear anywhere: `partner[other[old]]` with `other`
  unwritten, `root(cluster[new])` and `next(chain, old)` stay narrow, and so does a
  numeric variable written on copy that never reaches a cell index. Values `old`, `new` and
  0 are cells of the item's own box and add nothing. An earlier version refused reference
  writes in any model with read sets; the refusal is deleted.
- **Every cell as the fallback.** A referent whose cell the read set cannot name
  evaluates to every cell, as a fold does: a referent that mixes `old` and `new`
  (`ifelse(volume[old] > volume[new], partner[old], partner[new])`), one that uses a name
  the read set cannot bind, the sibling scan of `cluster_sibling`, and the values that
  reach a cell index above. No solver refuses such a model (D-332), but its phases on the
  CPU checkerboard run almost all inline, so it gains nothing from threads.
- **Logged reads and the generation check.** Every copy-time read of another cell's
  volume, and every column read through a referent (`_deref` and the other dereference
  helpers, `_alive_slot`, `_count_dead`), goes through `CorePotts.read_cell`. Moments are
  read after the cell's volume. The test log of `read_cell` then names every other cell
  the copy step reads, except in folds and sibling scans, whose read set is every cell.
  When the copy step is generated, a check walks its code: each referent argument of a
  dereference helper must be a recorded referent, a scan needs the read set of every
  cell, and each `link_at` or `angle_at` call must read the store of a relationship with
  an edge or angle energy. A miss is an internal error.
- **The check.** After the claim scan has stamped every cell an item can change (the box,
  and the cluster roots of the copy-zone cells under `Footprint(; cluster_roots)`), a
  second scan folds the read set of every copy-zone cell, once per cell and block. A read
  cell held by another block, or a cell whose cluster root another block holds, makes the
  phase run inline. The second scan dispatches on `reads`: with `nothing` it compiles to
  `false`, so models without read sets pay nothing and keep their kinetics.
- **Population folds (ruling 2026-11-28, kept).** A fold over the cells or sites in a
  drive, constraint or `@on_copy` update reads every cell, so its read set is every cell.
  Such a phase runs inline whenever two items touch a cell; in practice almost every phase
  does. No snapshot and no live policy. A running total per fold remains the fix if a model
  needs the speed.
- **Linked cells wider than a sub-region.** The copy zones of one phase cover the whole
  lattice, so a link whose two cells lie in the zones of two items makes the phase inline.
  Chains of cells larger than a sub-region therefore run almost every phase inline, as
  folds do: six linked 5² cells on 40 × 24 ran 318 of 320 phases inline, while six linked
  2² cells among unlinked ones on 48 × 32 ran about a fifth inline. An inline phase costs
  about one thread's sweep, which on Graner–Glazier (32.5 ns per site) is still below RL1
  at 8 threads (47 ns).
- **Angle terms.** Their copy-time reads are covered: the triples a copy changes have
  members at most two links from `old` or `new`, the members' moments change only through
  copies of the box owners, and the cell variables an angle term reads are ones no
  `@on_copy` update writes. The `check_algorithm` refusal of D-329 is deleted on every
  backend. On the CPU, angle terms are exact under `CheckerboardCPM`. A device keeps the
  lockless path, which does not run the check: a copy reads the centroids of neighbors
  that other blocks move at the same time, as for link energies and D-330 drive reads.
- **Tests.** Unit tests of the phase check against a brute-force classification
  (`checkerboard_passes_tests.jl`). In `test/read_sets_tests.jl`: the compiler's read sets,
  and their coverage of every logged read (edges, angles, a chain drive, a dereference
  drive, a constraint, an on-copy reference and a two-deep reference). The evidence that
  phases run as one launch are exact is the isolation check: every item of such a phase
  makes the same copies with the same ΔH as it does alone on the phase's start state.
  The evidence that the read sets are what makes them exact is its negative controls on
  six linked 5² cells, whose links cross work items: an edge-and-angle chain, an
  angle-only chain and a reference drive. Summed over 16 seeds of 10 MCS, they miss about
  1100, 1200 and 70 times without read sets, and never with them. On compact 2² cells
  (a chain with edge and angle terms, a reference drive, a fold, written references and a
  mixed referent) the check passes with most phases run as one launch; there the chain
  mostly lies within one item's zone, so this part shows that coloring phases still run,
  not that the read sets are needed. The per-copy brute-force ΔH check of an angle-term
  model under `CheckerboardCPM` checks the angle-term ΔH on that path only: its phases run
  one item after another on the calling task, so it cannot detect a missing read set. No
  thread-count equality test (D-359).

## D-368 CPU checkerboard: component schedule parked; side gains kept (2026-11-29; user ruling; implementer under D-332, D-359 and D-363; amends D-354 "R from the copy zone (RL-Q3)" and D-363 "R" and "The check")

Amended by D-370 (2026-11-30): the scan, the copy-zone and box claims, `Footprint(; other_cells)` and the one-task path are removed; every CPU phase is one launch.

Design record: `research/cb-scaling/design-note.md`. The component schedule is kept on the
branch `lp/cb-components` (commit "parked"), which is never merged, like `lp/rl1`.

- **Ruling.** The component schedule is parked: running the components of a phase as
  chains (union-find over the blocks, one launch of chains, a pool of search stacks,
  atomic stamps and relaxed loads) made Merks 2008 and Fortuna slower with threads.
  Thread scaling on the CPU will come from the separate lockless path after its kinetics
  check. The exact gains found on the way are kept on today's scan: the phase still runs
  inline when two items share a cell or one reads a cell another can change, and as one
  launch otherwise.
- **Why big-cell phases form one component.** A cell wider than the spacing reaches the
  copy zones of several neighboring items, so it joins their blocks; neighboring big
  cells join the next ones. In Merks 2008 one component holds about 70 % of the live
  items of a phase, and in Fortuna all of them (five cells on 80²). A chain runs its items
  one after another, so the component schedule cannot beat the inline run there, and its
  mark costs more than base's scan.
- **One-task path.** A phase that runs on one task anyway (one thread, or at most one
  workgroup of 256 blocks) skips the check and the launch and runs its blocks inline in
  block order. The condition is structural, not a tuned cutoff. Amended 2026-11-29 (user
  ruling, one-path audit): a model with a serial pass (deferred whole-cell searches, or an
  exact post check) never takes this path. An inline phase decides those searches in
  place and a launched one after the phase, so the shortcut made the decisions depend on
  the lattice size and the thread count. Such a model always takes the check.
- **Copy zone (amends RL-Q3).** An item claims the owners of its mobile sites and of their
  mobile proposal neighbors (the copy zone), not every cell of its box, unless the copy
  step reads or writes cells beyond `old` and `new`. The compiler states that as a fact,
  `Footprint(; other_cells)`, true by default. It is true for contact trackers, Euler
  characteristics, relationships, edge and angle terms and link rules, which write other
  cells. It is also true when a copy-step expression (an energy, drive, constraint,
  `@on_copy` right-hand side or the copy-scope temperature) reads a column that copies
  change (any column outside `_stable_columns`: volume, surface, moments, Euler numbers,
  pieces, cluster totals, cell variables that `@on_copy` writes) at a cell other than
  `old`, `new`, the owners of the target and the source and their cluster roots, such as
  a drive's `volume[owner[n]]` (`_reads_other_cells`, on the generated copy step). It is
  false otherwise. `@on_copy` writes only `x[new]`, `x[old]` or `x[target]`, so its
  writes need no box. With the fact, the scan claims the box around each
  mobile target (all offsets, frozen cells included), and with `cluster_roots` the
  cluster roots of the box cells as well as of the copy-zone cells: a box cell's cluster
  totals can be read (`cluster_volume[owner[n]]`) while another item changes them.
- **Frozen sites.** A copy needs a mobile target and a mobile source, and the mobility mask
  changes only between sweeps, so the copy zone, the null test and the read cover count
  only mobile sites. A frozen cell, such as Merks 2008's frame, no longer makes a phase
  run inline.
- **Null items.** An item whose mobile sites and their mobile proposal neighbors all hold
  the site's owner makes only null copies (`block_attempt!` returns at `a == b`), so it
  claims nothing. The test is fused into the scan: the copy zone is read once, and the
  claims start at the first site whose zone shows a second owner.
- **Read cover: the read sets, or the box (amends D-363 "R").** The read pass folds only
  the read sets of copy-zone cells of items that are not null. Without `other_cells`, a
  copy reads box cells outside them only as site values, which no other item writes in
  the phase, or through columns that no copy changes (kinds, clusters, cell variables
  that no `@on_copy` update writes). A read set cannot hold a cell that a site names
  (`volume[owner[n]]`), so such a read sets `other_cells`, and the box claims cover it.
  (Review correction: the first version claimed the read sets alone covered every read,
  which missed `volume[owner[n]]` in drives. No gate model reads that way, so none
  changes; a 96² model with such a drive missed in 92 of 2515 items over 5 MCS with the
  copy-zone claim, and in none with the box.)
- **Scan start.** Whether two items share a cell does not depend on the order of the scan,
  so each scan starts at the block that held the last shared cell found. Without this,
  Merks 2008's scan, which no longer stops at the frame cell, walked further before its
  first shared cell (4.7 against 1.9 µs per phase at 4 threads), and its step got 8-11 %
  slower at 4 and 8 threads.
- **Measured** (PC, AMD Ryzen AI Max+ 395, cores 12, 12–15 and 12–15 with 28–31, fresh
  processes, no other load, 20 MCS after 5, median of three interleaved runs, ns per site
  and MCS, base cf8f667c → this branch; sweep, then whole step):

  | case | 1 thread | 4 threads | 8 threads |
  |---|---|---|---|
  | Graner–Glazier 576², step = sweep | 33.2 → 33.2 | 33.0 → 32.9 | 32.5 → 33.2 |
  | Graner–Glazier 1152², step = sweep | 33.0 → 33.0 | 32.9 → 32.8 | 32.4 → 33.2 |
  | Merks 2008 202², sweep | 24.4 → 21.2 | 24.3 → 22.0 | 28.9 → 25.6 |
  | Merks 2008 202², step | 109.4 → 106.3 | 45.9 → 43.7 | 50.8 → 47.5 |
  | Fortuna 80², sweep | 29.5 → 19.6 | 29.6 → 20.4 | 33.6 → 23.7 |
  | Fortuna 80², step | 59.6 → 51.3 | 39.2 → 29.8 | 42.0 → 32.2 |
  | Wortel Act 100², step ≈ sweep | 26.9 → 15.2 | 26.9 → 14.2 | 26.9 → 14.1 |

  Every phase of these cases still runs inline; the gains are in the check. Per phase at
  4 threads, the scan takes 0.3 µs on Merks 2008 (base 1.7) and 1.4 µs on Fortuna (base
  19.9); Wortel Act (144 blocks) skips it. Graner–Glazier at 8 threads: over nine pairs,
  base ran 32.1–34.3 and this branch 33.0–33.4, and the parent commit 03acfe6f ran
  32.3–33.8, so the difference is within the run-to-run spread. The parked component
  schedule had made Merks 2008's step at 4 threads 47.5 → 94.0 and Fortuna's 40.3 → 70.6,
  while Graner–Glazier 1152² went 33.3 → 25.5 at 4 threads and 33.6 → 20.0 at 8.
- **Equality (one-off, outside the repository, D-359).** 20 MCS at 4 threads against the
  same run with every phase forced inline in block order gave equal ownership, volumes
  and accepted counts for Wortel Act, Merks 2008, Fortuna, Graner–Glazier 576² and 1152²,
  and Graner–Glazier 480² with 3 × 3 cells one medium site apart (the same tiling on 240²
  ran 198 of 320 phases as one launch). Not in the repository.
- **Parallel phases in the gate models.** The scan run on every phase of 5 MCS: no gate
  model with more than 256 blocks gets a phase that runs as one launch (Merks 2008 202²,
  Fortuna 80², Graner–Glazier 576² and 1152² run all 320 inline, as on base). The narrower
  claims free phases only on models of at most 256 blocks (Wortel Act 100²: 47 of 320
  against 0; OpenVT reference: 2 against 1), which run on one task anyway. OpenVT
  monolayer and Akeeb run every phase as a coloring, as before.
- **Tests.** A brute-force oracle of the phase check (150 random layouts, four phases each,
  cluster roots, read sets, null items, frozen sites, copy zone against box) that compares
  the conflict and the null flags, a frozen frame and a frozen cell next to the medium,
  two box cells of one cluster in two items' boxes (inline only with the root claims),
  zero allocations of the scan, the read-set isolation check of a model that reads box
  cells only as site values (`test/read_sets_tests.jl`), the isolation check of a model
  whose drive reads `volume[owner[n]]` (the box claim, no misses; with the copy-zone
  claim, misses) against a control whose drive reads `kind[owner[n]]` (the copy-zone
  claim), and the `other_cells` fact for contacts only, a contact fold and a linked
  chain.

## D-370 CPU checkerboard: lockless at every thread count, in the device's form (2026-11-30; user ruling; implementer under D-332 and D-359; amends D-343, D-359, D-363 and D-368)

- **Ruling.** `CheckerboardCPM` on the CPU runs every phase as one KernelAbstractions
  launch with no conflict scan, the form a device already uses. Its work items read cell
  columns live and commit through the same atomic hooks as on a device (volume, surface,
  moments, pieces, `@on_copy` adds). Deferred whole-cell searches (`Global` without a
  window, cell-scope `pieces`) still go to the serial pass after each phase.
- **Removed.** The CPU phase scan (`_phase_conflict!`, `_scan_item!`, the claim stamps,
  roots and boxes, `_read_conflict` and its read-set claims), the inline phase path, the
  one-task shortcut of D-368, the cache fields `claim` and `host`, and the compiler facts
  that existed only for the scan: `Footprint(; cluster_roots)` and
  `Footprint(; other_cells)`, with `_copy_footprint`, `_other_cell_writes` and
  `_reads_other_cells`. The read sets (`CPMFunction.reads`) stay: the compiler still emits
  them for a later read layer, and the tests still check that they cover every read.
- **Evidence (tier 2, `~/lpwork/lockless-cpu/README.md`, probe `c21452a19`).** The
  lockless arms at 4 and 8 threads (`ll4`, `ll8`) pass against `SequentialCPM` and
  against the exact CPU checkerboard on every observable for Graner–Glazier sorting and
  foam (144², 256 seeds), Wortel Act with a `Global` veto (200², 1024 seeds), a segmented
  rod model with read sets (576², 3456 cells, 64 seeds), and Wortel Act at 576², sparse
  and confluent (64 seeds). Where lockless deviates from `SequentialCPM` (Act msd and
  persistence, +4 to +6 %), the exact checkerboard deviates by the same amount, and
  lockless against exact stays within 0.5 %. The negative controls fail: one phase of
  stale cell columns on every Act decision fails three to six observables, and a stale
  read of 10 MCS on every rod decision fails the diffusion constant. On the CPU, at most
  0.035 % of decisions face a conflicting commit on another thread within 1 µs (none for
  the rods). The volume column equals a recount at the end of every run.
- **Why.** The scan made every phase of every gate model with more than 256 blocks run
  inline (D-368), so the CPU checkerboard did not scale with threads. The rods ran at
  3.3 ms per MCS lockless at 8 threads against 14.8 ms for `SequentialCPM` and 14.9 ms
  for the exact checkerboard.
- **Accepted costs.** A CPU run on more than one thread no longer repeats from its seed.
  A run on one thread still does, as does a phase of at most 256 blocks (one workgroup,
  run in order on the calling task). `accepted_energy_change` is exact only in those two
  cases. One thread is slower than the scan's inline path: about 7 % on the probe, and
  6 % on the branch (Graner–Glazier 576², 5184 blocks, timing cores, 18 repeats per arm
  over two alternating rounds: median 33.9 against 32.1 ns per site and MCS). At 8
  threads the same case runs at 8.2 against 32.3 ns (3.9 times faster). The formal A/B
  is separate.
- **Caveat: KernelAbstractions 0.10.** On KA 0.9 the CPU backend gives each task a
  contiguous chunk of workgroups, so items running at the same moment are hundreds of
  blocks apart and races are rare. KA 0.10 moves the CPU backend to POCL, which schedules
  work differently. Tier 2 is rerun after that switch.
- **Device tier 2 (rods, 2026-11-30, `~/lpwork/lockless-build/dev/`).** The rod model
  in Float32 on ROCm (`CheckerboardCPM`, 64 seeds of 1000 MCS) passes against
  `SequentialCPM` on the CPU (Float32, 64 seeds) on all 14 observables (ratios 0.992 to
  1.005), and against the CPU checkerboard on one thread (no races) on all 14. The
  positive control (a second `SequentialCPM` seed set) passes; the negative controls fail
  (stale link and chain reads refreshed every 10 MCS: the diffusion constant, 0.916;
  every 50 MCS: four observables). The volume column equals a recount at the end of every
  device run. The device ran at 2.0 ms per MCS.
- **Caveat: Act.** Wortel Act gains little from threads until LatticeFields' Polyester
  loops move to KA: after a `@batch`, Polyester's workers spin for milliseconds and hold
  the threads that the sweep's KA tasks need.
- **Tests.** The scan's tests are deleted: the phase-check oracle, the read-set isolation
  checks, the cluster-root and `other_cells` facts, and the zero-allocation check of the
  scan. Exact energy checks of `CheckerboardCPM` use one workgroup or one thread, or a
  tolerance of 1 % of the energy change with more threads (as the device tests do).
  Trajectory comparisons on the CPU checkerboard use one workgroup per phase or a model
  without a volume term, so their order does not matter. Volume and surface columns are
  still checked against a recount after threaded runs.
