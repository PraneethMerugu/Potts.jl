---
name: julia-release-channel
description: "User 2026-11-12 — the default juliaup channel moved to the release channel (1.13.3); all work on the release channel from now on"
metadata:
  type: feedback
---

User, 2026-11-12: "i changed the default channel to 1.13.3. we will be doing work on the release channel moving forward."

**Why:** the monorepo targets the released Julia, not a pinned older patch release.

**How to apply:**
- The juliaup default channel is the release channel (1.13.3 at the time of the ruling). Everything that launches `julia` on this machine resolves through `~/.juliaup/bin/julia`, so the default is what the pueue shim (`~/potts-queue/julia-scoped.sh`, `POTTS_JULIA_BIN`), the CI runner (`$HOME/.juliaup/bin` on PATH) and the builders use.
- A Julia minor change invalidates the shared depot's compile cache: resolve, instantiate and precompile each copy once after the switch. Do not let a gate run interleave two Julia versions inside one run.
- `julia = "1.12"` in the Project.tomls is caret compat for the julia entry, so 1.13 resolves without edits.
- CI is affected too: the runner copies `~/potts-ci/Manifest.toml` as the last green Manifest, so the first run after the switch re-resolves and the manifest diff step reports the dependency change.

Related: [[ci-push-cadence]], [[pc-kill-policy]], [[full-run-pc]].
