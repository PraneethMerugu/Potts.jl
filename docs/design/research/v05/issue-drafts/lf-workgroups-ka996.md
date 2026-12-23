# LatticeFields: a one-item workgroup on the CPU backend would hit KA#996

Draft (not opened). Parked by the #316 review (KA 0.10 port, PR 1).

## What

`Schedule.workgroups!` (`lib/LatticeFields/src/schedule/workgroup.jl:103-133`) launches
`_workgroups!`, which runs `@synchronize` after every phase. On KernelAbstractions 0.10
the CPU backend is PoCL. There, a workgroup of one work item runs the code after a
barrier twice (KernelAbstractions.jl#996, pocl/pocl#2418; the fix, pocl#2419, is in no
JLL as of pocl_standalone_jll 7.2.3+9).

## Exposure

- Production: the solvers launch `WG = 256` items per workgroup (`workgroup.jl:11`), so
  no production launch has one item.
- Tests: `lib/LatticeFields/test/solvers/workgroups_tests.jl:24` (`KAExec`) passes
  `l.wg` to `workgroups!` on `KA.CPU()`. No current case uses `wg = 1` (all solver
  launches use `WG`), but a future case with `wg = 1` would see each phase after the
  first one run twice, and a reduction would add twice.

## Proposal

Refuse `wg == 1` on the CPU backend in `workgroups!`, as CorePotts refuses 1 lane for its
barrier kernels (D-403, `_check_min_lanes`). Or add a test-side assert in `KAExec`. Remove
the check once a fixed PoCL ships (the CorePotts `@test_broken` canary for KA#996 shows
when).

## Not in scope of #316

PR 1 changes no LatticeFields kernel shape (scope freeze).
