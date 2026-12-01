---
name: fortuna-p65d-corrections
description: "Fortuna (repro 14) P6.5d must follow the paper, not sketch 14's code-derived values — J_cyto–lamellipodium 20, conversion p = c·(1 − V3/V3_target) on actual V3"
metadata:
  node_type: memory
  type: project
  originSessionId: 00b71228-ec8f-4fd3-92d7-7f364902f36b
  modified: 2026-10-13T23:46:18.993Z
---

From the 14 spec owner (2026-10-13), under [[paper-over-code]]: `sketches/14_nucleus_migration.md` predates that rule and follows the 14a code in two places.
1. J_cyto–lamellipodium = **20** (Table 1, 14a p.2807). The sketch's 10 comes from CellMig3D.py:230 (C1); keep it only as a code-evidence variant.
2. Conversion rule: p = c·(1 − V_3/V_3^target) on the **actual** lamellipodium volume V_3 (14a p.2806). The sketch uses the code's target-volume form (C2). c is unstated: calibrate it under D-156, starting from the code's 0.1.

3. V_3^target is fixed at φ_l·V_cell (14a p.2806), not a per-cell variable, so the block reads `p = c * (1 - volume[to] / (φ_l * V_cell))`. It does not depend on a dead referent's defaults (spec owner, 2026-10-13, P6.5b ruling 6b).

4. In the P6.5b fixture, `p = c*(1 - volume[to]/V_target[to])` is 0/0 = NaN when the lamellipodium is absent (V_target of the medium is 0). Use φ_l·V_cell directly (paper audit, 2026-10-13).
5. Ruling (spec 14 l.627–630): targets are fixed from t = 0, with no V_target transfer.
   - The cytoplasm target is (1 − φ_n − φ_l)·V.
   - The starting ball is sized to that target plus the 216-site nucleus, using strict `< Rad`.
   - p = c·(1 − V₃/(φ_l·V_cell)).
   - The MSD tracks the nucleus centre of mass in xy.
   - The code's original ball was about 4,200 sites over target, and the cell collapsed.

**How to apply:** pass both to the P6.5d test author and implementer verbatim. They don't affect P6.5a–c.

6. Spec owner, 2026-10-14 (D-244): on the S = 0 synthetic, the `:paper` Fürth fit reached |S| = 0.058, but Fortuna's headline is S = 0.02 (14a p.2809; B6/F21 target S only). P6.5d tests must:
   - check S with both `:paper` and `:lsq`;
   - size replicates so SE(S) is well below 0.02;
   - add a synthetic oracle at S = 0.02 on Fortuna's sampling (track length, Δt grid).
