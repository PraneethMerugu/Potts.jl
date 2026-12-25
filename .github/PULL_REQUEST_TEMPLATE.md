## Summary
- What changed and why:
- Linked issue / milestone:

## Prior Art, Dead Ends & Write Set Checked
- Checked `docs/agent-memory/MEMORY.md` / `docs/design/DECISIONS-INDEX.md` / recent `git log`:
- Disjoint write set verified:

## Verification (Fresh Process / `pueue` / Kaimon `run_tests`)
- [ ] Formatting (`Runic`) & QA (`CorePotts_qa`, `PottsDynamics_qa`, etc.)
- [ ] CPU tests (Kaimon `profile=` runs / the gate, `GROUP=Gate`: paste `summary.txt`)
- [ ] ROCm GPU + `DeviceIRScan` (`GROUP=GPU` when touching `src/`, `lib/CorePotts/src/`, `lib/LatticeFields/src/`, or `ext/`)
- [ ] Performance (`benchmark/gate.jl`, and a targeted `benchmark/ab.jl` if the generated sweep code changed, D-390)
- [ ] Docs build (`julia --project=docs docs/make.jl` if docs/docstrings changed)

Notes / measured output:
