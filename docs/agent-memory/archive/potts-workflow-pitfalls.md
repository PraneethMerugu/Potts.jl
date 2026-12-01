---
name: potts-workflow-pitfalls
description: "Non-obvious traps in the Potts ecosystem checkouts (second clone, stale local mains, SCDPotts env wiring)"
metadata:
  node_type: memory
  type: project
  originSessionId: 2bb31e3e-64c9-4d17-9136-d38cfb9c1c89
  modified: 2026-09-29T08:13:23.684Z
---

- A **second clone** of Potts.jl exists at `CPM 1.6/Potts.jl` (outside PottsEcosystem). It holds unique branches and the `.worktrees/native-act-leader-follower/*` integration worktrees.
- SCDPotts' environment is wired to those worktrees, not to the PottsEcosystem checkouts.
- Local `main` branches lagged `origin/main` as of 2026-09-29. Always `git fetch` and compare against `origin/main` before judging branch state.
- The PottsEcosystem Potts.jl Manifest is stale (it resolves the rc1 siblings). Build throwaway environments in /tmp instead of resolving the user's Manifests in place.
- PottsMonorepo uses one gitignored workspace Manifest. After merging a branch that adds a dependency (even a stdlib, e.g. `Logging` in P6.2a2), run `julia --project=test -e 'using Pkg; Pkg.resolve()'` in the main checkout before the merge checks, and in `../PottsWorktrees/ab-base` (its own Manifest copy) before any `ab.jl` run, or every suite fails at precompile with "does not have X in its dependencies".
- Related: [[potts-rewrite-plan]], [[parallel-items]]

**Docs deploy (2026-10-08).**
- Build on the PC with `POTTS_DOCS_PUBLISHED=true` from main.
- rsync `docs/build` to the Mac, replace `dev/` in a gh-pages worktree, then commit "Deploy dev docs from main <sha>" and push.
- The build copies `published/.gitignore` and `models/.gitignore` (`*`) into the output. Delete every `.gitignore` under `dev/` before `git add`, or the published pages are silently left out.
- Grep the build for `docs/references`, private-sheet words, hostnames and IPs before pushing (D-183).

- **Never kill PC processes by pattern over ssh.** In `ssh host 'pgrep -f X …; kill $P'`, the remote shell's own command line contains X. The match picks up that shell and kills the session; this happened twice on 2026-10-09. Have queued scripts write `$!` to `~/potts-ci/<name>.pid` and kill by that PID. For anything non-trivial, scp a setup script and run it with `bash`.

- **Scratch envs garbage-collect the shared depot.** `Pkg.add` in a scratch environment auto-runs Pkg GC on the shared `~/.julia`. On 2026-10-15 a probe agent's run deleted 88 package installs. Set `JULIA_PKG_GC_AUTO=false` for scratch envs. PottsMonorepo and CorePotts re-instantiated fine afterward. The standalone `Potts.jl/` clone (Sept 17) fails anyway, because LocalMath lacks its Statistics dependency; that clone is stale and the failure is unrelated to the GC.
