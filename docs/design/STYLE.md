# Docs writing style

These rules borrow the writing rules of ASD-STE100 (Simplified Technical English). They do
not adopt its controlled dictionary. Technical terms, Julia names and a paper's notation
are always allowed. How strictly the rules apply depends on the page tier (§1).

## 1. Page tiers

| Tier | Pages | Rules that apply |
|---|---|---|
| **Narrative** | `index.md`, `getting_started.md`, `tutorials/*` | §3, §4 and §5, and the narrative rules below. §2 only for numbered steps and install instructions |
| **Procedural** | `workshop.md`, `faq.md`, the *Usage* and *Examples* parts of docstrings, run and install instructions | All of §2, §3, §4 and §5 |
| **Reference** | `manual/*`, `api.md`, `experimental.md`, `modelingtoolkit.md`, `performance.md`, the tables of `coming_from.md` | §3, §4 and §5; §2 as guidance |
| **Paper** | `models/*`, `published/*`, reproduction write-ups | §4 only, and only where the paper does not say otherwise. The paper's terms and symbols win (see *Docs paper fidelity*). Explain a paper term once with the glossary term: "the paper's *differential adhesion* (our contact energy `J`)" |

**Narrative rules.** These pages are where a reader decides to stay.

- Open with the biology or the picture, not with the software: "Cells follow chemicals."
- Say why a step matters before you say how to do it, in one sentence.
- State what the model shows. Give its limits once, in one sentence, with a link to the published
  model.
- Do not open with "You will learn" or close with "What you learned". Close with one link to
  the next page.

## 2. Procedural rules

1. **One instruction per sentence.** Write it as a command: "Set `T = 10`." Do not write
   "You may want to set `T` to 10."
2. **At most 20 words** in an instruction sentence. Code spans count as one word.
3. **Number the steps** when their order matters. One step is one action and its result.
4. **Put a warning before the step it applies to.** §5 rule 3 says which hazards need one. Use
   `!!! warning`, and start with the consequence: "This overwrites `sol`." Use `!!! note` for
   things that are not hazards.
5. **Name the condition first:** "If the lattice is 3D, set `spacing`." Do not write
   "Set `spacing`, if the lattice is 3D."
6. **Show the expected result** after a step whose outcome is not obvious, for example a
   printed value, a figure or the run time on the reference machine.

## 3. Sentence rules

1. **Use the active voice.** "PottsDynamics.jl derives ``\Delta H``", not "``\Delta H`` is
   derived". The passive voice is fine when the actor does not matter ("cells are
   removed when their volume reaches 0").
2. **At most 25 words** in a descriptive sentence. Split a long sentence at its "and",
   "which" or semicolon.
3. **One topic per sentence, and one topic per paragraph.**
4. **No filler words:** *simply*, *just*, *easily*, *obviously*, *of course*, *note that*,
   *it should be noted*.
5. **Say what a thing does, then how.** The first sentence of a page or section says what
   it gives the reader.
6. **Use numbers and units**, not *fast*, *large* or *a few*: "about 3 s per 1000 MCS
   on a 200 × 200 lattice". §5 rule 6 says where timings live.
7. **Use a list for three or more parallel items**, and a table for items that share
   attributes.

## 4. Terminology

Use one term for one concept, everywhere. The first column is the term to use. An alias is
allowed only where the table says. Never use the words in the *Avoid* column.

### Spelling

Use American spelling everywhere: prose, docstrings, code comments and new identifiers.
Write *neighbor*, *neighborhood*, *color*, *center*, *gray*, *modeling*, *behavior*,
*tumor*, *-ize*. Keep British spelling only inside a quoted title or a direct quote.

### Glossary

| Use | Meaning | Alias allowed | Avoid |
|---|---|---|---|
| **site** | one lattice point | *pixel* (2D) or *voxel* (3D), once, when introducing *site* | lattice cell, grid point, node |
| **lattice** | the grid of sites | *grid*, in the concept introduction only | mesh, board |
| **cell** | the set of sites with one cell number | — | domain (in the biological sense), blob, object |
| **cell number** | the integer that a site holds (σ in the papers) | σ, in maths | spin, label, ID (outside code) |
| **medium** | cell number 0, the space around the cells | *ECM*, only where a paper says ECM | background, empty, void |
| **kind** | the class of a cell (`@kinds`) | *type*, once, as "(also called a type)" | cell type, species, tau (outside a paper's notation) |
| **frozen kind** | a kind whose cells never move (`[frozen]`) | *obstacle*, for the cells of a frozen kind | fixed, wall (unless the paper says so) |
| **energy** ``H`` | the sum of the `@energy` terms | *Hamiltonian*, in paper and reference tiers | energy function, cost, objective |
| **energy change** ``\Delta H`` | the change in ``H`` caused by one copy | — | delta energy, dH |
| **contact energy** `J` | the energy per pair of neighboring sites of different cells | *adhesion energy*, where a paper says so | surface tension (unless the paper means it), bond energy |
| **volume** | the number of sites of a cell, also in 2D | *area*, only in a 2D paper's notation (`V₀` is still `V₀`) | size, mass |
| **target volume** `V₀` | the volume that the volume term prefers | *target area* in a 2D paper's notation | preferred size, rest volume |
| **copy** | writing the source site's cell number into the target site | — | spin flip, index copy, flip |
| **copy attempt** | one proposed copy and its accept or reject decision | *proposal*, for the choice of source and target only | trial, update, move |
| **target site**, **source site** | the site that changes, and the site whose cell number is copied | — | destination, origin |
| **neighborhood** | a set of neighbor offsets (`@neighborhoods`, `@lattice … neighborhood =`) | *relation*, only in CorePotts, where it names the resolved type (`Relation`, `CorePotts.relation(spec, lattice)`, the `relation =` keyword); known exceptions in public PottsDynamics names, to be decided in the export split: the `relations` field and keyword of `PottsDynamics.PottsPart` (`PottsDynamics.part(sys)`, the `PottsSystem` constructor) and the `relation` argument of `PottsDynamics.count_contacts(contact_partner, pred, relation)` | stencil, kernel |
| **proposal neighborhood**, **contact neighborhood** | the neighborhood for copy sources, and the neighborhood for contact energy | *copy neighborhood*, in `coming_from.md` only | — |
| **neighbor site** | the other site of a contact pair: `neighbor(x)` reads it, `neighbor_kind` is its kind | — | neighbor cell, for a site |
| **neighbor cell** | a cell that touches a given cell: `neighbors(r)` folds over them, `CorePotts.contact_neighbors(g, c)` lists them | — | neighbor site, for a cell |
| **link**, **link variable** | a tie between two cells of a `@relationship`, and a variable with one value per link (`rest(bond)`, or `rest(link)` for the model's only relationship) | — | edge, edge variable |
| **temperature** `T` | the Metropolis temperature | *motility*, only in a paper that uses it | noise, fluctuation amplitude |
| **Metropolis rule** | accept with probability ``\min(1, e^{-\Delta H / T})`` | — | Boltzmann acceptance, Glauber (unless that rule is used) |
| **MCS** | one Monte Carlo step: as many copy attempts as there are sites | *Monte Carlo step*, at first use on a page | sweep (see below), time step, step, iteration, tick |
| **sweep** | the `@sweep` protocol, or the copy-attempt phase in `@schedule` | — | do not use *sweep* to mean one MCS |
| **time step** | the step of an ODE or PDE solver | — | MCS, step (alone) |
| **replicate** | one of several runs that differ only in the seed | *trajectory*, in `EnsembleProblem` code (`trajectories = 4`) | realization, sample, repeat |
| **ensemble** | a set of runs solved together (`EnsembleProblem`) | — | batch (unless it means a batch of jobs) |
| **seed** | the integer that fixes the random streams | — | random state, RNG key |
| **backend** | the KernelAbstractions device (`CPU()`, `MetalBackend()`, `ROCBackend()`) | *GPU*, when only GPUs are meant | device (outside code), accelerator |
| **remove** (a cell) | take a cell out of the model (`@remove`); its sites go to the medium or to a cell | *removal*, for the event (`stats.lifecycle.removals`) | retire, delete |
| **division plane** | the plane that splits a dividing cell: a named plane (`along = minor_axis()`) contains the named axis, and a normal (`normal = v`) is perpendicular to the plane | — | division axis (for a normal) |
| **site conversion** | a pass (`@convert_sites`) that moves single sites from one cell to another, each with a probability | *conversion*, for the event (`stats.lifecycle.conversions_deferred`) | convert (alone, it reads as Julia's type conversion) |
| **halve** | the division state rule `x => Halve()`: the parent's `x` is split equally between the two daughters | — | split (`Splits` is a layout layer) |
| **lag** | `lag(x, k)`: the value of `x` at the end of the MCS `k` before the current one | *history*, for the stored values | `Pre(x, k)` (`Pre(x)` is the value before the update) |
| **border** | the layout layer `Border(kind; width)`: one cell that owns the sites near the lattice edge | — | frame (a frame is a saved snapshot) |
| **ModelingToolkit** | the SciML package | *MTK*, after the first use on a page | ModelingToolKit |

### Adding a term

Add a row when a page introduces a concept that users must name. Before adding a synonym,
search the docs for the term already in use (`grep -rn` under `docs/src`) and keep it.

## 5. Page shape

These rules set the order and the length of a page. They apply to every tier but Paper.

1. **Show it first.** A tutorial opens with its result: a figure or a video, after at most 80
   words. A manual page shows a working example within its first 150 words.
2. **Comment the code, do not narrate it.** Say what a line is in a comment on that line. Use
   prose for why, and for what surprises people.
3. **Limits go last.** Put refusals and edge cases in one *Limits* section at the end. A
   warning goes before a step only if the step can lose data or give a wrong result without
   an error. This takes precedence over §2 rule 4.
4. **Say it once.** Each caveat has one home, and other pages link to it (table below).
5. **No internal evidence.** No decision IDs, test names, commit hashes or design-document
   paths in `docs/src`. Give the conclusion. `performance.md` may name a commit beside its
   timings, `modelingtoolkit.md` may name the test of its claims, and paper pages may cite
   their own evidence.
6. **Date a number or drop it.** If a measurement is out of date, remove it. Timings live in
   `performance.md`.
7. **Vary the rhythm in tutorials.** The 20-word limit applies to numbered steps, not to
   explanations.
8. **Table cells hold at most 25 words.** Move the rest to a list under the table. The
   translation tables of `coming_from.md` are exempt.

| Caveat | Home |
|---|---|
| what `remake` changes without compiling | `tutorials/scans.md` |
| our MCS and the MCS of Graner and Glazier | `getting_started.md` |
| compile times, run times, speed-ups | `performance.md` |
| checkerboard runs do not repeat from a seed | `manual/algorithms.md` |
| which GPUs are tested | `tutorials/gpu.md` |
| Morpheus's signs and scalings | `coming_from.md` |
| a dead cell keeps its slot | `manual/lifecycle.md` |
