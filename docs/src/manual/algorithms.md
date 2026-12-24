# [Choosing an algorithm](@id manual-algorithms)

`solve(prob, alg)` takes one of two sweep algorithms, `SequentialCPM` and
`CheckerboardCPM`. `SequentialCPM` has a faster option, `skip_interior = true`. All of them
sample the same model: the same energy, constraints, acceptance law and proposal
neighborhood. They differ in the order in which copy attempts are made, in where they run,
and in what that order does to the kinetics.

| Algorithm | Backends | Dynamics | Use it for |
|---|---|---|---|
| `SequentialCPM()` | CPU | one copy attempt at a time, each at a uniformly drawn mobile target site: the classic CPM | the reference dynamics, against which the reproductions are defined |
| `SequentialCPM(; skip_interior = true)` | CPU | the same dynamics, drawing only boundary sites and skipping the interior picks exactly; equal in distribution to `SequentialCPM()` | the same runs, faster, when most of the lattice is medium or cell interior |
| `CheckerboardCPM()` | CPU and GPU | many copy attempts at once, at sites far enough apart not to interact; every site is a target once per MCS on average | GPUs and large lattices; kinetics close to `SequentialCPM`'s ([Kinetics](@ref manual-algorithms-checkerboard-time)) |

Both take `acceptance` and `proposal` keywords, which default to the model's
acceptance law and the problem's proposal neighborhood (see [Problems, solvers and
solutions](@ref manual-problems)). In both algorithms the source of a copy is drawn by the
proposal law, by default a uniformly drawn neighbor of the target in the proposal
neighborhood ([Proposal laws](@ref manual-algorithms-proposal-laws)); they differ in how
targets are chosen.

## [How `CheckerboardCPM` works](@id manual-algorithms-checkerboard)

The lattice is cut into blocks. Each block has `parts` sub-regions along each axis, each
`region` sites wide. A phase activates the same sub-region in every block, and one work
item per block makes its attempts there one after another. Each attempt reads the current
state and commits at once if accepted. Active sub-regions of two blocks are far enough
apart that their copies never read or write each other's sites. Each MCS draws
`parts^d` phases at random, so every site is a target once per MCS on average, as under
`SequentialCPM`. This is the scheme of Sultan et al. (arXiv 2312.09317).

Nothing is locked, on the CPU and on a GPU alike. Two copies in flight at the same time can
change the same cell: its volume and other totals change by atomic adds, and each copy
reads them as they are. Cell trackers stay exact. A copy also reads the cells it depends
on (link partners, chain neighbors, referenced cells, folds over the cells) as other copies
change them. A copy whose decision needs a whole-cell search (a `Global` connectivity veto
without window, the `pieces` tracker off its local fast path) is decided after its phase
by one work item, with no other copy in flight.

![The block layout: 3 × 3 blocks, each of 3 × 3 sub-regions 2 sites wide; the active sub-region is the same in every block](../assets/checkerboard-layout.svg)

| Keyword | Default | Meaning |
|---|---|---|
| `parts` | 8 in 2D, 4 in 3D (about 64 phases per MCS) | sub-regions per block along each axis; more parts put fewer copies in flight at once |
| `region` | the smallest the model allows | the side of a sub-region, in sites |
| `switches` | 1 | phases per sub-region per MCS; each makes 1/`switches` of the sub-region's attempts |

`stats.accepted` and `stats.committed` count the copies (they are equal: a copy commits
when it is accepted).

The spacing between active sub-regions, `(parts - 1) · region`, covers the distance a copy
reads and writes around its target. That distance covers what energies, drives,
constraints, `@on_copy` updates and the temperature read, and the window of a windowed
`Global` rule, so a wider read widens the default `region`. An `@on_copy` neighbor write
(`(x[n] ~ … for n in R(target))`, see [Updates](@ref manual-updates)) adds the radius of
`R` as the write distance. A written site also counts as read, so the spacing covers the
read plus the write distance, at least twice the write distance: no two work items read or
write each other's sites (exact per copy). A `contacts(r)` fold widens it wherever the
fold is read, since its counts are kept
up to date on every copy. A neighborhood read only at the MCS boundary (division and link
rules, `@before_mcs`/`@after_mcs` updates, cell ODEs, `@observed` quantities) does not
count, whatever its radius. A `region` you pass that is too small for the model is an
error.

On a GPU, a phase with fewer than 256 blocks leaves the device mostly idle, and PottsDynamics
warns once; such a lattice runs as fast or faster on the CPU. When a lattice has at most
640 blocks and they fit in one workgroup of the compiled sweep kernel (its largest
workgroup: 1024 on ROCm, and it can be lower on Metal or CUDA for a kernel that uses many
registers), each MCS is one launch instead of one per phase: the phases run in one kernel,
apart by workgroup barriers, with the same attempts in the same phases. One workgroup runs
on one compute unit, so a larger lattice launches per phase, which spreads each phase over
several. A model with copies decided after their phase keeps one launch per phase: a
`Global` veto without a window, or pieces off their local fast path. The CPU always
launches per phase.

## [Kinetics of `CheckerboardCPM`](@id manual-algorithms-checkerboard-time)

With the default of about 64 phases per MCS (8 parts per axis in 2D, 4 in 3D), the
kinetics match `SequentialCPM`'s within the statistical resolution of these checks (the
kinetics study, `docs/design/research/checkerboard-kinetics.md`): foam coarsening and cell
sorting on the CPU, the OpenVT chain relaxation time, the OpenVT monolayer cases (b) and
(f), Akeeb invasion at three parameter points, a 3D RPE sheet, and the persistence of an
Act cell. One deviation remains: an Act cell moves up to 6 % faster when its activity is
weak (λ_act = 100), and about 1 % faster at λ_act = 300. The tests repeat two OpenVT
comparisons at a small scale: the chain relaxation time, and the growth of a 128² reference
monolayer at a faster division rate, on the CPU and on the device.

- **Fewer parts, faster, less close.** Fewer parts per axis put more copies in flight
  at once. Copies of one cell in flight together each read the cell's totals from before
  the other's commit, so the kinetics drift further from `SequentialCPM`'s.
- **Live reads.** A copy can be decided on a cell total that another copy of its phase has
  just changed. In our kinetics checks on the CPU (cell sorting, foams, Act motility,
  linked segment chains), these reads moved no observable outside the checks' margins.
  `stats.accepted_energy_change` is exact only when the work items run in a fixed order
  (one Julia thread, or a phase of at most 256 blocks), and can otherwise differ slightly
  from the change of the energy.
- **Reproducible on one thread only.** On the CPU with one Julia thread, a run is the same
  from its seed on the same machine. With more threads, or on a device, the outcome
  depends on the timing of the work items, so the same seed does not give the same run.
- **Threads on the CPU.** Each phase runs in workgroups of 256 blocks, spread over the
  Julia threads; a phase of at most 256 blocks runs on the calling task. In a threaded
  ensemble, the workgroups of each trajectory share the threads with the other
  trajectories. Each phase waits for its slowest thread, so start Julia with fewer
  threads than free CPUs.

## Skipping the interior: `skip_interior = true`

### What it does

`SequentialCPM` makes `N` copy attempts per MCS, where `N` is the number of mobile sites.
Each attempt picks a mobile target site uniformly, then one of its proposal neighbors
uniformly as the source. A source that is off the lattice, frozen or of the same owner
ends the attempt, which still counts. When every proposal neighbor of the picked site
belongs to the same owner as the site (the inside of a cell, or open medium), the attempt
can only copy that owner onto itself: a null move, which changes nothing. On a lattice that is mostly medium, almost every attempt is null.

With `skip_interior = true`, `SequentialCPM` keeps the set of **boundary sites**: mobile sites with at least one
mobile proposal neighbor of another owner (frozen and off-lattice neighbors do not count).
It draws only from that set. The interior picks it does not make are accounted exactly:
between two boundary picks, the number of skipped picks is drawn at once from its exact
law, a geometric run length in the boundary fraction ``|B|/N``. So

- an MCS is still `N` attempts over all mobile sites, and `sol.stats.attempts` reports `N`
  per MCS, as under `SequentialCPM`;
- a run of skipped picks never crosses the end of an MCS, so the state after every MCS
  has the same law as under `SequentialCPM`, and **MCS time means the same thing**: drives,
  equations, `@after_mcs` updates and lifecycle rules see the same clock.

The boundary set is updated incrementally after each copy, division and removal, and
rebuilt after lifecycle events, `reinit!`, `derivative_discontinuity!` and a checkpoint restore.

### Equal in distribution, not bitwise

The sequence of non-null attempts has the same law as `SequentialCPM`'s, but it is drawn
from a different random stream: `SequentialCPM()` spends one draw on each null pick, and
`skip_interior = true` does not make those draws. With the same `seed`, the two settings give
different trajectories with the same statistics. Each setting is still deterministic on
its own: the same problem, seed and algorithm give the same run. Continuing from a
checkpoint is equal in law to an uninterrupted run, not bitwise identical.

### When to use it

Use it wherever you would use `SequentialCPM()` and much of the lattice is medium or cell
interior: a colony growing from one cell, such as the OpenVT monolayer, a few cells
migrating on a large lattice, or a dilute aggregate. The fewer boundary sites, the larger
the speed-up. A reproduction defined on `SequentialCPM()` can switch to it without
changing its targets, since the two are equal in law; the foam reproduction runs this way.

### Limits

- **CPU only.** `solve` or `init` with a non-CPU `backend` raises an `ArgumentError`; use
  `CheckerboardCPM` on a GPU.
- **One O(N) pass per MCS.** At the start of each MCS the state and the frozen mask are
  compared with a shadow copy, to catch writes made outside the sweep. On a nearly empty
  lattice this pass is a visible part of the cost: about 0.25 ms per MCS on 1400² (Mac, Apple
  Silicon, CPU; measured when the option was added).
- **Not a change to `CheckerboardCPM`.** `CheckerboardCPM` makes many attempts at once,
  which is a different dynamics, close to `SequentialCPM`'s (see
  [Kinetics](@ref manual-algorithms-checkerboard-time)). `skip_interior = true` is
  equivalent to `SequentialCPM()` by construction. `CheckerboardCPM` has no such option:
  an attempt at an interior site already ends after two reads there.
- **Proposal laws.** It works with [`UnlikeNeighbor`](@ref manual-algorithms-proposal-laws)
  and `MetropolisHastings()` as they are: the skipped picks are counted exactly, so the
  Hastings ratio needs no further factor.

### Example

A few cells on a mostly-medium lattice, run with and without the option. The attempt counts
agree exactly; the accepted counts are random, with the same expected value.

```@example boundary
using PottsDynamics
using PottsDynamics.Layouts

@potts_model Dilute begin
    @kinds medium cell
    @lattice Lattice((60, 60); neighborhood = Moore(1))
    @energy begin
        Volume(cell; target = 25.0, strength = 1.0)
        contacts => 8.0 * (kind != neighbor_kind)
    end
    @sweep Metropolis(; temperature = 8.0)
end
@named dilute = Dilute()
op = layout(Tiling((5, 5); region = (21:40, 21:40), spacing = 5, kinds = [:cell]), dilute)
prob = PottsProblem(dilute, op, (0, 20); seed = 1)

seq = solve(prob, SequentialCPM(); save_everystep = false)
bnd = solve(prob, SequentialCPM(; skip_interior = true); save_everystep = false)
(; sequential = (seq.stats.attempts, seq.stats.accepted),
   boundary = (bnd.stats.attempts, bnd.stats.accepted))
```

### Measured evidence

The acceptance test is `lib/PottsModels/test/acceptance/boundary_site_proposal_tests.jl`.
It passes at both tiers (SMOKE: 102 checks, 2 skipped by tier; FULL on the PC:
106 checks, every ``|z| \le 2.4``). Each check is held to a false-failure probability of
at most 10⁻³ and has a negative control.

- **Exact law.** On a 2 × 4 lattice with two cells (6050 states), an independent oracle
  computes `SequentialCPM`'s exact stationary law and its exact laws after one and two
  MCS. The states under `skip_interior = true` follow all three (χ² z-scores below 3.72), with
  `SequentialCPM` as the positive control of the oracle.
- **Time equivalence.** On 60² with four cells (2.8 % cover), accepted copies in MCS 1
  (mean and variance), accepted copies over MCS 1–10 and the mean squared centroid
  displacement over 10 MCS agree with `SequentialCPM` (Welch tests, 2000 runs each).
- **Growth curves.** On the OpenVT reference model, the growth curves log₂ N against time
  agree with `SequentialCPM`'s (SMOKE: an exact permutation test, p ≥ 10⁻³; FULL:
  ``|z| \le 3.89``).
- **Boundary set.** It equals a from-scratch recompute after every step, division,
  removal, `reinit!` and direct state write.
- **`SequentialCPM()` unchanged.** Two bitwise records of `SequentialCPM()` runs still match,
  and its performance A/B passes (worst candidate/base 1.010 against a margin of 1.032).

Speed-ups over `SequentialCPM()`:

| Case | Speed-up | Machine and backend |
|---|---|---|
| 400², 169 cells of 7 × 7 (5 % cover) | 4.40× | PC (AMD Ryzen AI Max+ 395), CPU, single thread, pinned |
| OpenVT case (a), 1400², one cell to 10⁴ cells | 2.83× (178 s against 504 s) | PC (AMD Ryzen AI Max+ 395), CPU, one run each |

The docstring: [`SequentialCPM`](@ref).

## [Proposal laws and the Hastings correction](@id manual-algorithms-proposal-laws)

The proposal law draws the source of a copy at a target site `t`:

| Law | The source of a copy at `t` |
|---|---|
| a neighborhood, such as `VonNeumann(1)` (the default) | a uniformly drawn neighbor of `t` in the neighborhood; a neighbor in the cell of `t`, a frozen one or one off the lattice ends the attempt |
| `UnlikeNeighbor(VonNeumann(1))` | a uniformly drawn neighbor of `t` in another cell, mobile and on the lattice; with none, the attempt ends |

Set the law in the model, `@neighborhoods proposal = UnlikeNeighbor(Moore(1))`, or for one
solve, `SequentialCPM(; proposal = UnlikeNeighbor(Moore(1)))`. An attempt that ends still
counts, so one MCS is `attempts · N` attempts under both laws. Under `UnlikeNeighbor`, fewer
attempts end, so more copies are proposed per MCS and the kinetics per MCS are faster.

Neither law is symmetric: the probability to propose a copy differs from the probability
to propose its reverse. So `Metropolis` and `Barker` do not sample the Boltzmann law
exactly. `MetropolisHastings()` corrects this. It accepts a copy with probability
``\min(1, R\, e^{-(\Delta H - \varepsilon)/T})``, where ``R`` is the probability to propose
the reverse copy divided by the probability to propose the copy. At the target, let ``m``
be its mobile proposal neighbors on the lattice, ``n_a`` those in its old cell and ``n_b``
those in the new one:

- the uniform law: ``R = n_a / n_b``;
- `UnlikeNeighbor`: ``R = n_a (m - n_a) / (n_b (m - n_b))``.

When ``n_a = 0``, the reverse copy cannot be proposed, so ``R = 0`` and the copy is refused.
A cell therefore never loses a site that has no proposal neighbor in the same cell, such
as its last site.

The correction is an algorithm choice: `SequentialCPM(; acceptance = MetropolisHastings())`
or `CheckerboardCPM(; acceptance = MetropolisHastings())`, on every backend and with
`skip_interior = true`. Each phase of `CheckerboardCPM` keeps the Boltzmann law, so the
checkerboard samples it too. Use the correction when equilibrium statistics matter. For a
reproduction, keep the law of the paper: published CPM models use uncorrected Metropolis,
and their kinetics are defined by it.

The size of the bias depends on the model. In the package's oracle test (three cells on a
3 × 3 lattice where each site is a neighbor of every other), the stationary law of plain
Metropolis is 0.33 (uniform law) and 0.20 (`UnlikeNeighbor`) from the Boltzmann law in
total variation, and the corrected chains match it.

```@example laws
using PottsDynamics
using PottsDynamics.Layouts

@potts_model Unlike begin
    @kinds medium cell
    @lattice Lattice((40, 40); neighborhood = Moore(1))
    @neighborhoods proposal = UnlikeNeighbor(Moore(1))
    @energy begin
        Volume(cell; target = 25.0, strength = 1.0)
        contacts => 6.0 * (kind != neighbor_kind)
    end
    @sweep Metropolis(; temperature = 8.0, attempts = 2)
end
@named unlike = Unlike()
prob = PottsProblem(
    unlike, layout(Tiling((5, 5); region = (11:30, 11:30), kinds = [:cell]), unlike),
    (0, 20)
)
sol = solve(prob, SequentialCPM(; acceptance = MetropolisHastings()); save_everystep = false)
sol.stats.attempts == 20 * 2 * 40^2     # 2 attempts per site in each of 20 MCS
```
