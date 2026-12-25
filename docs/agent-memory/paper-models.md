# Paper Models, Reproductions & OpenVT Policy

Scientific fidelity, publication policy, and current status of the 12 PottsDynamics.jl paper models (`lib/PottsModels/`).

## 1. Core Paper Policies (`D-048`–`D-050`, `D-146`, `D-154`–`D-156`, `D-185`)

- **All 12 models, no fallback set (`D-154`):** Every model is built from public `using PottsDynamics` primitives alone (bare-module guardrail + sibling test in `lib/PottsModels/test/siblings_tests.jl`).
- **Paper over code (`D-154`, `D-219`, `D-327`):** The published manuscript wins over authors' reference code whenever they conflict (e.g., OpenVT manuscript over TST; Fortuna `J_cyto–lam = 20`, extension-only drive, outer ball radius `R`). Author code is research evidence only.
- **Deviations table (`D-154`):** Every reproduction page (`lib/PottsModels/reproductions/<nn>_<model>.jl`) includes a 4-column deviations table (our value, paper value, suspected cause, author-question status). No cross-framework speed comparisons in the PottsDynamics.jl paper (`D-154`).
- **Ship provisional (`D-155`):** Unresolved author questions never block a model; ship provisional and log questions in `docs/design/research/author-questions/` (gitignored; sent only by the maintainer). Reverse-engineer unstated details via arithmetic/screens first (`D-234`, `D-235`).
- **Visuals & docs style (`STYLE.md`, `D-172`, `D-183`, `D-185`, `D-249`):**
  - American spelling everywhere (`STYLE.md` STE rules).
  - Categorical per-cell colors separating neighbors (`D-172`); **no cell outlines** in publication output: `pottsplot` outlines by default, so pages pass `boundaries = false` (`D-396`; the OpenVT consortium-figure exception went with `D-372`).
  - Runs shown as videos (stored as release assets, never edited after publish—immutable tags, `D-146`). FULL data goes under `lib/PottsModels/reproductions/data/<nn>/` with commit + Manifest.
  - Never name local paths, hostnames, IPs, `docs/references/`, or private sheets in public pages (`D-183`, `D-195`). Delete `published/.gitignore` and `models/.gitignore` before `gh-pages` deploys (`potts-workflow-pitfalls`).
- **License (`D-181`):** MIT at root and in each `lib/` package.

## 2. Status of the 12 Paper Models + OpenVT (`ROADMAP.md`)

| # | Model | Status | Next / Blocker |
|---|---|---|---|
| 01 | **Merks 2006/2008** | Shipped provisional (`D-153`, `D-202`) | `P6.3f` video clock overlays + `P6.3g-v` video re-render (`merks_vasculogenesis`) |
| 04 | **Jiang 1999 (Foam)** | Shipped provisional (`D-190`, `D-210`, `D-236`) | F1 shear gate / non-F1 deviations logged (`D-230`) |
| 05 | **Bauer 2009** | Not started (`P6.9`) | `W2.1` (`G1b`), `W2.2` (`G1c`), `G2` if §8b picks per-cell uptake |
| 06 | **Jiang 2005** | Not started (`P6.11`) | `W2.1` (`G1b` `@retire => ref`) |
| 07 | **Bauer 2007** | Not started (`P6.8`) | `W2.3` (`G11b` `RandomSide`/`CanonicalSide`), `G2` if per-cell uptake |
| 08 | **FBCA 08a/08b** | Deferred until after the paper (`D-387`, #202, 2026-12-09) | Dynamic-FBA library in its own repo + PottsDynamics package extension (#202); `W3.2` (`G8`) is merged |
| 09 | **Graner–Glazier 1992** | Shipped (`D-072`, `D-166`, `D-239`) | Osborne/Chaste retired; late coarsening recorded deviation (`D-151`) |
| 10 | **Akeeb 2026** | Shipped (`D-143`, `D-163`, `D-191`, `D-241`) | Closed (`μ = 24`, CC3D 4.3.1 vs ≥ 4.7.0 connectivity note) |
| 11 | **Jafari Nivlouei 2021** (`11a`) | Not started (`P6.10`, `D-346`) | Model build (uses `G1a` + count trackers; no `G6` needed) |
| 12 | **Zajac 2000/2003** | Not started (`P6.7`) | `W5.3d` `interfaces(k, k)` (#173, unblocked; mean contact point as the provisional default, `D-386`), `G6` `neighbors`/`contact`; `RL3` per-pair store done (`D-383`) |
| 13 | **Starruß 2007** | Mechanisms merged (`D-329`, `D-330`); angle terms run on `SequentialCPM` and lockless `CheckerboardCPM`, CPU + GPU (`D-363`, `D-370`) | Model build (no `SequentialCPM`-only release, `D-332`) |
| 14 | **Fortuna 2020 (14a) / Thomas 2022 (14b) / Dal-Castel 2025 (14c)** | `14a`/`14b` merged (`D-327`, `D-331`); `14c` not started | `14c` (`P6.7b`, needs callback/`G1d` `@terminate`); `W6.1` `14a`/`14b` FULL runs + page wait until Waves 0–5 finish (`D-353`, ~5–6.5 days on `full14`) |
| 15 | **OpenVT Monolayer** | Models + analysis only (`D-148`–`D-150`, `D-372`) | Submission package, `OPENVT_PACKAGE_BULK`, reproduction page and `data/15` removed (`D-372`); `test/openvt_algorithms_tests.jl` compares `CheckerboardCPM` with `SequentialCPM` (Welch, `Analysis.welch_test_table`) |
