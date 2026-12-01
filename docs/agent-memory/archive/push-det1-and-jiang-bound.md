---
name: push-det1-and-jiang-bound
description: Merge lp/det1 (31b6f194) into the monorepo push candidate and tighten test/fields_jiang.jl 2-step vs 12-step BackwardEuler bound to 1e-5 (2026-11-13 user rulings)
type: feedback
---

Two durable rulings given by the user on 2026-11-13:

1. Merge `lp/det1` (`31b6f194`, `CheckerboardCPM` per-phase cell snapshot) into the `monorepo` push candidate alongside `lp/f415` and `lp/f415pins` (`a5ddba27`) so `PottsModels` `-t 4` CI shards pass `p6_0ai`.
2. Tighten the F3-18 2-step vs 12-step `BackwardEuler` tolerance in `test/fields_jiang.jl:143` from `NEWTON_EPS` (`~1e-3`) to `1e-5 * max(1.0, maximum(abs, b[n]))`, recorded under `DECISIONS.md` D-F4-15b.
