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

## Result (2026-12-24)

The campaign ran once, at commit `cce940f71`, on the PC (Julia 1.13.4, 12 threads, about 4 minutes). It made 1,509 runs at the published point: 503 seeds in each of the three arms. `results.toml` has every number.

- **Sample size.** The pilot (seeds 1:40) gave n = 503 from divisions (SD of d = 27.2) and 205 from singles (SD of d = 10.2). The larger one was used, and it is below the cap of 600.
- **Equivalence.** Both paired TOSTs pass. The critical z is 3.29 (α = 5e-4 each).

| Statistic | Mean, arm O | Mean, arm N | Mean d = N − O | 99.9 % interval of d | Margin δ | z | Verdict |
|---|---|---|---|---|---|---|---|
| divisions | 587.65 | 587.03 | −0.62 | [−4.25, 3.00] | 6 | 4.87 | equivalent |
| singles | 203.47 | 202.59 | −0.88 | [−2.51, 0.76] | 3.50 | 5.29 | equivalent |

- **Negative control.** Arm C (`pp = 0.45`) against arm O has mean d = −59.07 divisions and z = −48.0. It fails the TOST, as it must.
- **Pilot seeds.** The pilot sets n and the singles margin, and its seeds are also in the test. Without them (seeds 41:503), z is 4.59 for divisions and 4.98 for singles, so both verdicts stay the same.
- **Band re-baseline** (arm N, seeds 1:200). Divisions are 588.3 ± 17.5 (mean ± SD), so the band of a four-run mean is [557.6, 618.9]. It was [556.3, 613.7]. This band uses the unrounded values, 588.275 ± 1.75 · 17.521. `papers_tests.jl` and D-397 use the rounded 588.3 and 17.5, which give [557.7, 618.9]. The paper's 578 and the mean of seeds 1:4 (582.25) are inside. Singles are between 174 and 226, and a leader leads in all 200 runs.

### Generated code

`main` at `2c560f599` and this branch at `cce940f71` have the same code hashes, so D-390 asks for no A/B. For the gate case `akeeb_99x60`:

| | Fingerprint, both sides | `sizeof(p)`, `main` | `sizeof(p)`, branch |
|---|---|---|---|
| `Float64` | `0xa22253adeea9111f` | 120 bytes | 128 bytes |
| `Float32` | `0x8d0de5522fc17a02` | 60 bytes | 64 bytes |

The parameter object `p` grows by one number, `pp`. The effect on speed was not timed.

### Continuity with D-082 (reported, not tested)

At 99 × 60, 120 seeds per arm:

| | Arm O | Arm N | D-082 (StableRNG) |
|---|---|---|---|
| first division, MCS (mean ± SD) | 198.4 ± 20.5 | 199.0 ± 21.2 | 186.1 ± 20.3 |
| seeds with no division by MCS 200 | 58 | 59 | 28 |
| mean divisions by MCS 300 | 39.4 | 40.0 | 49.4 |

The two arms agree with each other, but both start to divide later than D-082 recorded. Arm O uses the old clocks, so the clock source does not explain the shift. Its cause was not investigated. At the published size, D-082's 589.7 ± 14.7 divisions (seeds 1:40) are close to both arms.
