# PC job queue

Branch checks and heavy sweeps on the PC run through [pueue](https://github.com/Nukesor/pueue) (v4.0.4 in `~/.local/bin`, daemon managed by `pueued.service`) and host scripts installed in `~/potts-queue` (mirrored from this directory).

| Lane | pueue group | Cores | Runs | Gives way to |
|---|---|---|---|---|
| S: suites | `suites`, 1 at a time | 0-11/16-27 (`parallel.sh` layout) | `item.sh`: instantiate, frozen check, `.github/ci/parallel.sh`, optional docs/extras | CI (kill and re-run), an A/B (drain) |
| M: heavy models | `heavy-models`, 1 at a time | 0-11/16-27 (`CPUWeight=25`) | `heavy-model.sh`: long model sweeps in `potts-models.slice` (`40G` cap) | CI and A/B windows (wait/drain) |
| A: A/B | `ab`, 1 at a time | 12-15/28-31 (`ab.jl` pinning) | `ab.sh`: drains `suites`, `heavy-models`, and active slices, then `benchmark/ab.jl` | nothing (exclusive quiet window) |

Every Julia process runs under `julia-scoped.sh` (`40G` `MemoryMax`, `0` swap).

## Queueing and Status

```bash
~/potts-queue/lane-status.sh
P=~/.local/bin/pueue
s=$($P add -p -g suites -l q8 -- ~/potts-queue/item.sh q8 <commit> --docs)
$P add -g ab -l q8-cpu --after $s -- ~/potts-queue/ab.sh q8 ~/potts-ci/<base> ~/potts-ci/q8 all cpu
$P add -g heavy-models -l sweep1 -- ~/potts-queue/heavy-model.sh "$PWD" 7200 - "julia --project=. script.jl"
```

- **Kaimon test routing:** `kaimon-register.sh add <worktree>` registers the checkout and test environments in `~/.config/kaimon/projects.json` using `kaimon-julia.sh`. A test run (Kaimon sets `KAIMON_TEST_RUN_ID` and `KAIMON_TEST_PROFILE`) waits for `ab`, `ci_busy` and `suites` (`potts-wait.sh`), takes `gate.lock` (shared; exclusive for `profile="Gate"`), and runs inside `potts-gates.slice` with `HSA_OVERRIDE_GFX_VERSION` unset.
- **The gate:** `gate.sh <worktree> ['<lanes>']` runs `GROUP=Gate` (test/README.md) by hand or as a pueue `suites` task: the same waits, `gate.lock` exclusively, logs in `/tmp/gate-<worktree>`. Each lane runs through `lane-julia.sh`: pinned to the cores of a free slot (`POTTS_GATE_CPUS`), in its own 40G scope bound to the gate's scope (`BindsTo=`), with `timeout -s KILL` inside the scope. Cancelling or killing the gate's Julia stops its lanes.
- **Holding lanes by hand:** `pueue pause --group suites --wait && pueue pause --group heavy-models --wait`, touch `~/potts-ci/lane-s.hold`, and remove it + `pueue start --group suites && pueue start --group heavy-models` when done.

## Setup

`setup.sh` configures `~/.config/pueue/pueue.yml`, enables `pueued.service`, and creates `suites`, `ab`, and `heavy-models` with parallelism 1.
