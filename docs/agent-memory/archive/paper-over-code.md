---
name: paper-over-code
description: "Source precedence for reproductions — the published paper/manuscript wins over the authors' codebases (e.g. OpenVT manuscript over TST); use both for research"
metadata:
  node_type: memory
  type: feedback
  originSessionId: 39c27b1c-fa1e-4cb8-9f30-8e5af32171d9
  modified: 2026-10-09T08:05:47.076Z
---

When a paper and the authors' code disagree, follow the paper. Codebases are still used as research evidence: they fill gaps where the paper is silent and suggest suspected causes. For OpenVT, if the consortium manuscript is accurate on a point, choose it over TST (or any other framework's) implementation.

**Why:** user ruling 2026-10-09, during the proposal-law clue research. The reproductions target the published science, not one implementation.

**How to apply:**
- In specs and deviation tables, cite the paper as the target. Cite code only for unstated details, or as a suspected cause of a gap.
- When code contradicts the paper (e.g. TST divides on target area), record the conflict as a deviation or an author question; do not silently adopt the code.

Related: [[docs-paper-fidelity]], [[openvt-monolayer-benchmark]], [[paper-model-list]]
