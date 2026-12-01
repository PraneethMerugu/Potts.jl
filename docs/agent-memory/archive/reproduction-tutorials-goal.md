---
name: reproduction-tutorials-goal
description: "Goal for the Potts.jl paper models — most-accurate reproductions from the papers/code we have, plus docs tutorials usable to approach original authors for collaboration"
metadata:
  node_type: memory
  type: project
  originSessionId: 39c27b1c-fa1e-4cb8-9f30-8e5af32171d9
  modified: 2026-09-30T04:22:16.820Z
---

User goal (2026-09-30): every reference model in [[paper-model-list]] should be as accurate a reproduction as possible using only the on-disk sources (PottsMonorepo/docs/references/: PDFs, supplementary/, codebases/ with SOURCES.md; all gitignored), and ship with docs/tutorials that teach users to build the best reproduction. The user will show these tutorials to the original authors (Merks, Glazier, de Almeida, Osborne, Deutsch/Starruß, Damiani, Jafari Nivlouei, etc.) seeking "perfect reproduction" and paper collaboration.

Paper-grounded specs live in PottsMonorepo/docs/design/research/model-specs/NN_*.md (every claim cited to file/page/eq or code file:line; paper-vs-code discrepancies and author questions listed).

**Why:** the tutorials double as outreach — accuracy, provenance and honest deviation lists are the selling point.
**How to apply:** never state a parameter without a citation; keep paper-vs-code deviations explicit; tutorials should show provenance, deviations, side-by-side validation against published figures, and open questions for the authors. Related: [[potts-rewrite-plan]], [[performance-over-exactness]]

**Reverse engineering first (user, 2026-10-13):** "the goal is that we do as much reverse engineering of these models, then approach these authors hoping for collaboration".
- Before any author contact, infer unstated details ourselves. Use pre-registered screens like the foam Eq 2 screen (spec 04 §5.4), cross-figure consistency, digitised figures and released code as evidence. Don't park a model behind a "wait for the author" hold.
- Approach authors late, with a near-complete reproduction (page, videos, deviations table) plus a short list of "we inferred X from Y, can you confirm?" questions. That is the collaboration pitch.
- Dr Jiang is internal (PI, an author on foam, Bauer 2007/2009 and Jiang 2005), so asking her stays cheap. Even so, reverse-engineer first there too, so her answers confirm an inference rather than starting from nothing.
