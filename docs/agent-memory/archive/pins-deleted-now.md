---
name: pins-deleted-now
description: "User 2026-11-12 — get rid of ALL pinning; option D: delete the pins now with no replacement and no re-pin"
metadata:
  type: feedback
---

User, 2026-11-12: "get rid of all pinning", then "so option D". Option D was stated as: delete the failing pins now, no replacement (as opposed to re-pinning, version-gating, holding the push, or landing replacements first).

**Why:** the Julia 1.13 switch moved every pin at once on the push head: about 179 failing sites across 12 PottsModels acceptance files (fingerprint literals `P60*_FINGERPRINTS`, `P60BK2_IR`, digests), `FAM_PINS` in LatticePDE (a 1-ulp change in `repr(sum)`) and the F2 guard in LatticeFields (921 records). A pin only detects change; on a version bump it fires without saying anything about correctness.

**How to apply:**
- Delete pin assertions, pin tables, pin fixtures and the machinery that exists only to maintain them (`lib/PottsModels/test/frozen.toml`, `frozen.jl`, `tools/frozen_diff.jl`, the two frozen CI steps, `DSL_NAMES`, `GD_PINS`/`GD_F415`, `FAM_PINS`).
- No replacement, no re-pin, no version gate, no tolerance tweak. Behavioral assertions stay: oracles, invariants, conservation, convergence orders, refusals, brute-force comparisons, and any test comparing two runs to each other.
- This supersedes the earlier "remove each pin only after its replacement has landed" condition.
- Log the removals under a DECISIONS entry per area, naming the TS-R2 item ids (R1, R3, R4, R5, R6, R8).
- Frozen-file edits remain under the standing OK ([[frozen-edits-ok]]) but the frozen mechanism itself is now deleted.
- Worktrees: `PottsWorktrees/lp-pins-pm` (PottsModels) and `lp-pins-lf` (LatticeFields, LatticePDE, Potts root), both branched from 9adc2be7.

Related: [[no-model-pins]], [[ordinary-tests-over-parity]], [[julia-release-channel]].
