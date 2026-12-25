# Scripts of the ROCm PC (`rocm-pc`)

How to run tests on this PC: [tools/kaimon.md](../kaimon.md). `main-sync.yml` installs the first four scripts in `~/potts-queue` after a push to `main` that changes this directory.

| Script | What it does |
|---|---|
| `julia-scoped.sh <julia args>` | Julia in its own systemd scope: 40G of memory, no swap. Use it for every direct Julia run, inside `timeout -s KILL <secs>`. |
| `ab.sh <base-dir> <cand-dir> <cases> <cpu\|rocm>` | One paired A/B (`benchmark/ab.jl`) by hand, alone on the machine. |
| `kaimon-register.sh add\|remove\|list` | Allows a worktree's Julia projects in Kaimon. |
| `kaimon-julia.sh` | The Julia that Kaimon starts: the same scope, and for a test run a wait for CI jobs. |
| `nightly-bench.sh` | The nightly A/B of `main`. It runs only in its CI job (`.github/workflows/nightly-bench.yml`). |

## The lock

`~/potts-queue/ab.lock` (`flock`) keeps timed runs alone on the machine. There is no queue and no daemon.

- `julia-scoped.sh` and Kaimon test runs hold it shared, so they run beside each other.
- `ab.sh` and `nightly-bench.sh` hold it exclusively. They start when the running ones end, and new ones wait for them.
- The kernel releases the lock when the last process that holds it ends, also after a kill. Up to a minute can pass after an A/B, while a helper of `tools/exclusive.sh` ends.
- `flock` does not favor an A/B that waits: stop starting runs to let it start.
- Kaimon REPL sessions and CI jobs do not take the lock. `ab.jl` itself waits for CI jobs and other GPU clients, and reports a timed run that something disturbed.

To see whether an A/B runs now:

```bash
flock -ns ~/potts-queue/ab.lock true && echo "no A/B" || echo "an A/B is running"
```

Two host settings are not in the repository: the user slice `potts-gates.slice` (55G for all Kaimon test runs together), and the Kaimon server.
