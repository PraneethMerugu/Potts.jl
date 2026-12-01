---
name: docs-paper-fidelity
description: "In docs, any published (paper) model is shown as close to the paper as possible; deviations stated explicitly"
metadata:
  node_type: memory
  type: feedback
  originSessionId: 2bb31e3e-64c9-4d17-9136-d38cfb9c1c89
  modified: 2026-10-01T21:07:15.551Z
---

When docs use a paper model, build it as close to the paper as the merged code allows (paper parameters, rules, equation numbers), via the shipped constructor's paper defaults — never a simplified/retuned variant labelled as the paper model. Reductions (lattice size, run length) are stated as "paper: X; here: Y" with a differences table.

**Why:** user, 2026-10-01: "if we use a paper model, lets make sure the docs include the model as close to the paper as possible right now" (docs used to teach the lab).

**How to apply:** brief every docs writer/verifier with this; check it at docs review. Related: [[reproduction-tutorials-goal]], [[paper-model-list]].

Also (user, 2026-10-01): "instead of pictures of the state, lets show videos in the docs" — runs are shown as videos (`record_potts` → mp4 embedded with `<video>`); measurement plots stay static.

Also (user, 2026-10-01): "the goal is for use to show a paper run in each docs" — every page using a paper model features a full paper run (paper lattice, initial state, parameters, length) as a video, precomputed offline by `docs/paper_runs/<model>.jl` into `docs/src/assets/paper_runs/<model>.mp4` + `.toml` sidecar; small in-build runs only teach the code.
