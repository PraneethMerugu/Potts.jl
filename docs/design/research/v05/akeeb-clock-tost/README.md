# D-397: Akeeb clocks from the model's default, end-to-end check

This directory holds the end-to-end check of D-397 (#125). It compares the Akeeb clocks drawn by the model's `clock` default (arm N) with the clocks of the old `akeeb_state` (arm O). The design is in `../akeeb-defaults-design-2026-12-13.md`, §3.2 and §3.3.

## Design

- The runs are paired by seed `s` at the published point: 500 × 300, J_LF = 2, μ = 24, PP = 0.5, `SequentialCPM(; proposal = VonNeumann(1))`, capacity 4000.
- Both arms use the layout `akeeb_state(; seed = s)` and the run seed `s`.
  - **Arm O** gives the old clocks in the operating point, from `PottsDynamics.layer_rng(s, :clock)` with the recipe of `akeeb_state` at main `4f70d6b94`.
  - **Arm N** leaves the clocks to the default.
  - **Arm C** (the negative control) is arm N at `pp = 0.45`.
- The statistics are paired TOSTs on d = N − O, with α = 5e-4 each:
  - divisions, with margin δ = 6;
  - singles, with margin δ = 0.37 σ̂ of singles from the pilot.
- **Sample size.** A pilot over seeds 1:40 gives n = ⌈24.4 σ̂_d²/δ²⌉, clamped to 40:600.
  - Arms O and C run over seeds 1:n.
  - Arm N runs over seeds 1:max(n, 200), because the band re-baseline needs 200 seeds.
- **Negative control.** Arm C against arm O must fail the divisions TOST.
- **Continuity with D-082** is reported, not tested. At 99 × 60 it gives, for seeds 1:120 per arm:
  - the first division MCS;
  - the number of seeds with no division by MCS 200;
  - the mean number of divisions by MCS 300.

## Deviation from the design note

§3.2 names "divisions at 701". The campaign runs `(0, 700)` and measures with the papers band's own metrics instead (`lib/PottsModels/test/papers_tests.jl`, the Akeeb item):

- divisions: `akeeb_metrics(...).divisions`, the live cells minus the initial cells;
- singles: `core_singles(...).singles`.

So arm N over seeds 1:200 gives the §3.3 band re-baseline directly, with no extra runs. The coordinator agreed to this on 2026-12-14.

## Run

From the worktree root, on the heavy-models lane, outside the gates:

```
~/potts-queue/heavy-model.sh <wt> 7200 <log> julia -t 12 --startup-file=no \
    --project=lib/PottsModels/test docs/design/research/v05/akeeb-clock-tost/campaign.jl
```

## Outputs

- `runs.tsv`: one row per run. A restarted campaign resumes from it.
- `results.toml`: the pilot, the TOSTs, the control, the means, the D-082 continuity numbers, the band re-baseline, and provenance (commit, Julia version, threads, host, times).

## Status

Not run yet.
