---
name: d279-julia113-baseskip-stub
description: Julia 1.13 fails to shadow Base exports like skip in top-level if/else soft scope inside p6_0bb_ab STUB; wrap in let and rename skips
metadata:
  type: project
---

Under Julia `1.13.3`, assigning a variable that shadows an exported `Base` binding (such as `skip`) inside a runtime-conditioned top-level `if/else` block and then reading it inside a nested `for` loop in the same block fails to shadow the `Base` binding (`MethodError: no method matching iterate(::typeof(Base.skip))` in `in`). Under Julia `1.12.6`, the same script shadowed `Base.skip` normally.

- Hit in `benchmark/test/p6_0bb_ab.jl:43-74` (`STUB` child script, marked non-frozen in `docs/design/DECISIONS.md:4841`), causing `1734 g-bench` to fail `47` / error `7` out of `190` (`ab.jl` and `gate.jl` themselves passed `136/136`, and frozen `benchmark/test/p6_0s_v7_tooling.jl` passed `32/32` on `1.13.3` in `pueue 1738`).
- **Ruling & Fix (`D-279`, commit `05dbab6b`):** wrap `STUB`'s body in `let ... end` (which also clears the `Assignment to f in soft scope is ambiguous` warning) and rename `skip` -> `skips` at both lines. Both `1.13.3` and `1.12.6` pass with zero warnings (`pueue 1741`, `1744`).
- Under Option A (`2026-11-13` user ruling), because `D-279` only modifies `benchmark/test/p6_0bb_ab.jl` and `docs/design/DECISIONS.md`, `1733 g-parallel` from `12432c45` (`EXIT=0`, `3777s`, all 6 suites green) is retained and the remaining gate stages (`g-bench -> g-cb-cp4-docs & g-pm-t1 -> g-lpde-rocm`) run on `05dbab6b`.
