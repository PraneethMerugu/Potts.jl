---
name: migration-2026-10-20
description: Project moved from the Mac (old account) to the PC (Orca agents) on 2026-10-20; how state was carried over and where to start
metadata:
  type: project
---
User, 2026-10-20: "move this project to a new claude account and to run it directly from the PC", and pick up where the field-compiler ("PDE machinery") chat and the RPE chat left off.
Carried over (in ~/PottsEcosystem/_migration on the PC): `potts-monorepo-all.bundle` (all 131 branches; nothing was pushed), `dirty/` (uncommitted diffs + untracked files per Mac worktree, with base hashes), `ignored/` (git-ignored HANDOFF.md), `RESUME-field-compiler.md`, `RESUME-rpe.md`. Cleanup 2026-10-20: legacy pre-monorepo repos, SCD studies and the OpenVT-2026-10-10 submission folder deleted from the PC (Mac still has them); 93 merged branches deleted; old transcripts not kept; RPE scratch data at research/rpe-plastic-area/data/scratch/.
**How to apply:** at the start of either thread, read its RESUME file first, then HANDOFF / the RPE README+MODEL3D. Rulings: code moved by git bundle (no publishing); RPE runs on the PC in its own pueue lane under the same caps (replaces "this chat only can use mac"). The field-compiler work was stopped mid-F2 by the user; see the brief §3.
Related: [[no-mac-compute]], [[pc-kill-policy]], [[rpe-research-thread]], [[field-compiler-autonomous-grant]].

**2026-10-20 (user):** the new setup is Orca (orca-ide) on the PC, which runs Codex/OpenCode agents. They read AGENTS.md (root + each checkout; checkout copies are git-excluded) and this agent-memory/ folder, not ~/.claude. Keep memory here.
