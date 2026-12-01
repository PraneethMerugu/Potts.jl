---
name: local-connectivity-3d-bias
description: Local() connectivity is irreversible; in 3D it locks surfaces and inflates volumes — use Simple()/Global() (2026-10-17)
metadata:
  node_type: memory
  type: project
  originSessionId: cc8d9009-941f-4dda-98be-653e8d37eb7b
  modified: 2026-10-17T21:38:49.204Z
---

`Local()` (CC3D rules, default) is not reversible: medium-losing copies untested, their reverses tested, loser-only test. In 3D it locks cell surfaces into sponges and pushes V above V₀ (+30 of 1000 at T = 8 Moore(1); VonNeumann(1) locks after 2000–4000 MCS). In 2D, `Local(; adjacency = :full)` freezes into a checkerboard. `Simple()` / `Global()` are exact. Not a kernel bug (oracles pass). Write-up: `docs/design/research/local-connectivity-reversibility.md` on local branch `research/local-connectivity-reversibility` (PottsWorktrees/local-conn-reversibility, not pushed); scripts in `research/rpe-plastic-area/conn_bias/`.

**Why:** RPE rung-2 sheet overshoot (+1.7 % body / +7 % apical) traced to this.
**How to apply:** for any 3D model, or 2D with `:full`, recommend `rule = Simple()` (or `Global()` if cells must enclose medium pockets); the default stays `Local()` per D-189/D-191 unless the user rules otherwise. Related: [[rpe-research-thread]].
