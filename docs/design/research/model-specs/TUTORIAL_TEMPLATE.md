# Template: paper-model reproduction pages

Every published model in `lib/PottsModels` ships one reproduction page. It has two readers.
A biology student wants to see the phenomenon, run it and change it. A referee, or an author
of the paper, wants to check every number. The page serves the first reader in the open and
the second in one collapsed audit. The audit loses nothing: provenance, every deviation and
every verdict are in it.

The four reference pages are `01_merks.jl`, `04_foam.jl`, `09_cell_sorting.jl` and
`10_akeeb.jl` in `lib/PottsModels/reproductions/`. Item (k) of
`lib/PottsModels/test/reproductions/01_merks_page_tests.jl` checks the layout below, and
item (l) that every code block parses. Add a new page's file name to `SHOWCASE` there.

## The seven bands

| Band | Heading | What it holds |
|---|---|---|
| 1. Question | the page title, `# # [⟨phenomenon⟩ (⟨authors, year⟩)](@id model-⟨name⟩)` | the biological question, the paper's answer, one status line |
| 2. Paper scale | `# ## ⟨phenomenon⟩ at paper scale` | the full-run videos, one biological sentence each |
| 3. Quickstart | `# ## Run this in 10 seconds` | a complete block to paste, one change with `remake`, a figure |
| 4. Model | `# ## The model at a glance` | the energy, a mechanism table, the `@potts_model` listing |
| 5. Validation | `# ## Visual validation against ⟨the paper⟩` | figures against the paper, then "Does it match?" |
| 6. Explore | `# ## Explore and measure` | variants, observables, the `@docs` block |
| 7. Audit | `# ## [Verification, provenance and parameter audit](@id audit-⟨name⟩)` | everything else, in one `<details>` element to the end of the page |

These are the page's only `# ##` headings, in this order. Use `# ###` for subsections.

### Band 1: the question

- Two to six sentences for a reader who does not know the paper: what the cells do, what is
  not obvious about it, and what the paper found.
- One status line in a quote block: "Paper reproduction" or "Paper reproduction,
  provisional", the citation with its DOI, the shipped constructor and a link to the audit.
- **The status line names what does not match.** A page with failed targets says so here,
  in biological words. The audit is not a place to hide a failure.
- No commit hashes, hardware, record paths or target ids.

### Band 2: paper scale

- Videos of the committed full run, from its release assets. If there is no full-run video
  yet, say what the video shows instead (page 04 uses short runs at the paper's lattice size).
- One sentence per caption, about the cells. Seeds, replicate numbers and code times go in
  the audit.

### Band 3: the quickstart

- The block runs as pasted: its own `using` lines, the shipped constructor, a layout,
  `PottsProblem`, `solve` and a `pottsplot!` figure.
- One `remake`, keyword or `@extend` that turns the paper's mechanism off or on, shown side
  by side with the first run.
- "10 seconds" is a promise about the solves after compilation. Measure it, and name the
  machine and the backend next to the time. Shorten the run if it takes longer.

### Band 4: the model

- The energy and the field equations, in the paper's notation.
- A table with three columns: biological mechanism, paper equation or page, statement in the
  model.
- The complete `@potts_model` listing. If the page defines the model again, the audit checks
  that it gives the same run as the shipped constructor.
- If the released code differs from the paper's text, say which one the model follows.

### Band 5: visual validation

- The paper's values against ours, on the paper's axes and units, mean ± SD.
- **Name the biology in titles, axes and legends**, not the audit's ids: "Cell–cell
  adhesion" with the subtitle "2008 Fig. 7", not "V-C4 · 01b Fig. 7"; "Bulk", not "P4";
  "ours (outside band)", not "fails R1". The audit maps each name to its id.
- Put loading and plotting code in a `<details>` element of its own, or hide it with
  `#hide`.
- End with `# ### Does it match?`: the number of checks that pass and fail, computed from the
  record, and a plain sentence for each deviation that matters (D-154). Link to the audit
  in a `# ` prose line: Documenter does not resolve an `@ref` inside `Markdown.parse`
  output, and the link is dead without a warning.
- A check that passes only after its definition was amended says so here, with both values.

### Band 6: explore and measure

- Two or three changes a reader is likely to try, and the model's observables on a run.
- The `@docs` block of the constructors, layouts and observables.

### Band 7: the audit

One element, opened right after the heading:

````julia
# ```@raw html
# <details><summary>Deviations table, every verdict, protocol, parameter sources, seeds and provenance (click to open)</summary>
# ```
````

It holds, in this order:

1. **The record.** The record directory, its commit, machine and thread count, what was run,
   and the map from the names in the figures to the target ids.
2. **Deviations** (`# ### Deviations`). The table below.
3. **Verdicts at a glance**, then the sources of the videos.
4. **Papers and sources.**
   - Full citations with DOIs, the version read and the erratum status.
   - Released code: repository URL and **commit hash**, and the supplementary files used.
   - The spec file and its sections.
   - A **reproducibility grade** (A/B/C, README §1) with a one-line reason.
5. **The model, term by term.** Each term of the energy, each drive, field equation and
   lifecycle rule with its source equation (for example "Eq. (2), p.2014") and its statement.
   Terms from released code carry `file:line`.
6. **The parameter table:** symbol | value | units | meaning | source (per-row citation) |
   stated / derived / code-only / calibrated. Read the values from the constructed problem.
   A calibrated value names its target and procedure. Add the units: lattice spacing, time
   per MCS and attempts per MCS (1 MCS = N attempts; INTERNALS F8).
7. **Pre-registered targets, pass rules and seeds**, the ensembles and every verdict.
8. **Open questions for the authors**, how to cite, the notice below, and the changelog
   (date | change | reason).

The notice: "This is an independent reimplementation; it has not been reviewed or endorsed by
the authors." Change it only when the authors have reviewed the page.

## The deviations table

Every failed, parked or provisional target is a row (D-154), and so is every difference from
the paper or the released code, including those the maintainer approved (README §4). The table
has four columns after the row label:

| Item | Ours | Paper | Suspected cause | Author question |
|---|---|---|---|---|

- **Ours** is our value or default, with the variant keyword that switches to the
  alternative. A value about our runs is computed on the page or loaded from the committed
  full-run record (`reproductions/data/<nn>/`).
- **Paper** is the paper's value with its citation. Where the released code or files
  differ, give their value too ("files: …"). "—" means the source is silent.
- **Suspected cause** says why we differ: a convention, a provisional default (D-155), an
  unstated value, a paper-internal conflict, or, for a failed target, the candidate causes
  tested and excluded.
- **Author question** is one of: "not an author question"; "not asked (on our open question
  list, README §5)" with the item number; "asked on ⟨date⟩"; "answered → ⟨D-entry⟩". Pages
  are public: they cite README §5 and the audit's open questions, never the internal PI sheet
  (Dr Jiang sends the letters, D-155).
- Failed targets come first. The main text of the paper names only the rows that matter.
- Performance-over-exactness choices (D-029) are rows too, for example Float vs integer ΔH or
  checkerboard vs sequential. Each one names the statistical test that shows it is harmless.
- Paper-internal inconsistencies are rows, with the reading we chose.

## Validation rules

- **Pre-registered tolerances.** Copy the target table from the spec's validation section:
  target | source (figure, table, CSV) | type | acceptance.
  - Commit it **before** the first full run. The page prints the commit of the table.
  - A tolerance may be changed later only as a new row that gives the reason. The original
    row stays.
- **Ensemble.** State n (at least the paper's replicate count), the seeds, the solver and the
  backend. Use `solve(EnsembleProblem(prob; prob_func), alg, EnsembleThreads(); trajectories = n)`.
- **Pass/fail table:** target | paper value | our mean ± SD (n) | tolerance | PASS/FAIL. FAIL
  rows stay visible with a short diagnosis.
- **Digitized curves** live in the repository with the figure, the method (for example "by eye
  from 300 dpi render") and the uncertainty.
- **Negative controls** (D-048): switching the paper's mechanism off must remove the effect.
- **Variant runs** for each deviation whose harmlessness is claimed in the table.
- **Freeze.** After the first full run, a page changes its targets, tolerances, seeds, run
  lengths or records only with a DECISIONS entry. A layout or prose change is one too (the
  precedent is D-185), and its reviewer checks that none of these moved.

## Where the files live and how they render

- **Source.** A Literate.jl script at `lib/PottsModels/reproductions/<nn>_<model>.jl`, where
  `<nn>` is the spec number in `docs/design/research/model-specs/`. Prose lines start with
  `# `.
- **Comments inside code start with `##`.** Literate reads an indented `# ` comment as prose
  and splits the block there, which breaks a `begin … end` or an `if … else` (#354).
- **Rendering.** Documenter renders each script as the paper's page in the "Paper models"
  section (D-185).
- **Build size.** The docs build runs a reduced ensemble, in the audit. The page reads its
  size from one line: `const FULL = get(ENV, "POTTS_FULL_REPRODUCTION", "false") == "true"`.
  - The full-size ensemble produces the published validation table and figures. Its outputs are
    committed under `lib/PottsModels/reproductions/data/<nn>/` with the git commit, date and
    hardware that produced them.
  - The page compares against these committed numbers. It never presents a reduced run as the
    validation result.
- **Numbers.** Every number about our runs is computed or loaded in the script. Values quoted
  from the paper are typed by hand and carry a citation.
- **Spec link.** The spec is the evidence base, and the page is its public face. Every claim
  about the paper cites the paper (page, equation, figure, table). Every claim about released
  code cites `file:line` at a pinned commit.

## API rules for the code cells

- **Public API only** (ROADMAP rules). The page builds everything from the published
  constructor and ordinary SciML calls: `Model(; params…)`, `layout`, `PottsProblem`, `solve`,
  `remake`, `EnsembleProblem`. It never calls internals, and the engine never gets a hook
  named after a model (AUDIT P-15).
- If a step needs a capability that does not exist yet, show the planned syntax in a block
  tagged `# planned:` and do not execute it. Link the feature id (README §2) and say what the
  page does instead. Syntax must follow `docs/design/AUTHORING.md`.
- **Plots** (D-410). `using CairoMakie` loads the recipes. `pottsplot` outlines cells by
  default (D-396); publication figures pass `boundaries = false` and add no `pottsboundaries`
  overlay (D-156). Show runs as videos, with `Makie.record` and `plt.index = i`.
- **Timings** name the machine (CPU or GPU model) and the backend (solver, thread count).

---

## Skeleton

Every `⟨…⟩` is a placeholder. Nothing here is a real result.

````julia
# # [⟨Phenomenon⟩ (⟨Authors, year⟩)](@id model-⟨name⟩)
#
# ⟨What the cells do. What is not obvious. What the paper found.⟩
#
# > **Paper reproduction** · ⟨citation⟩, doi:⟨link⟩ · shipped as [`⟨Model⟩`](@ref) ·
# > ⟨what does not match, in plain words⟩ ([audit](@ref audit-⟨name⟩))
#
# ## ⟨Phenomenon⟩ at paper scale
#
# ```@raw html
# <figure><video src="⟨release asset⟩" controls loop muted playsinline width="480"></video>
# <figcaption>⟨One sentence about the cells.⟩</figcaption></figure>
# ```
#
# ## Run this in 10 seconds
#
# ⟨What the block does, and what the change shows.⟩ On ⟨CPU⟩ (one thread) the solves take
# about ⟨t⟩ s after compilation.

using PottsDynamics, PottsModels, CairoMakie

@named model = ⟨Model⟩()
prob = PottsProblem(model, ⟨model_state⟩(; seed = 1), (0, ⟨mcs⟩); seed = 1)
sol = solve(prob, SequentialCPM(); save_everystep = false)
off = solve(remake(prob; p = [⟨:mechanism => 0.0⟩]), SequentialCPM(); save_everystep = false)

fig = Figure(size = (840, 320))
for (j, (s, title)) in enumerate(((sol, "⟨with the mechanism⟩"), (off, "⟨without it⟩")))
    ax = Axis(fig[1, j]; title, aspect = DataAspect())
    hidedecorations!(ax)
    pottsplot!(ax, s; color = :kind, boundaries = false)
end
fig

# ## The model at a glance
#
# ⟨Energy, mechanism table, `@potts_model` listing.⟩
#
# ## Visual validation against the paper
#
# ⟨Figures from the committed record.⟩
#
# ### Does it match?
#
# ⟨Counts from the record. One sentence for each deviation that matters.⟩
#
# ## Explore and measure
#
# ```@docs
# ⟨Model⟩
# ```
#
# ## [Verification, provenance and parameter audit](@id audit-⟨name⟩)
#
# ```@raw html
# <details><summary>Deviations table, every verdict, protocol, parameter sources, seeds and provenance (click to open)</summary>
# ```
#
# ### The record
#
# ### Deviations
#
# | Item | Ours | Paper | Suspected cause | Author question |
# |---|---|---|---|---|
# | ⟨failed target⟩ (**FAIL**) | ⟨mean ± SE, n⟩ | ⟨value, figure⟩ | ⟨causes tested and excluded⟩ | not asked (on our open question list, README §5 ⟨item⟩) |
#
# ⟨Sources, model term by term, parameters, targets, ensembles, verdicts, open questions,
# citation, changelog.⟩
#
# ```@raw html
# </details>
# ```
````
