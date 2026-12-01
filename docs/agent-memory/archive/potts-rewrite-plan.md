---
name: potts-rewrite-plan
description: "Potts ecosystem is being rewritten as a SciML-style monorepo; plan file, decisions, reference set, and preservation locations"
metadata:
  node_type: memory
  type: project
  originSessionId: 2bb31e3e-64c9-4d17-9136-d38cfb9c1c89
  modified: 2026-09-30T01:44:01.169Z
---

As of 2026-09-29 the user chose a **greenfield rewrite** (over in-place migration) of LocalMath/CorePotts/Potts/MakiePotts/PottsModels into one monorepo modeled on SciML (MTK-style codegen via build_function/RGF, CorePotts as symbolic-free numerical solver layer like OrdinaryDiffEq, fused KA kernels). Plan (original): `PottsEcosystem/MONOREPO_MIGRATION_PLAN.md`. **Current source of truth (as of 2026-09-29 later):** the monorepo `PottsEcosystem/PottsMonorepo` (branch `monorepo`), design docs in `PottsMonorepo/docs/design/` (ROADMAP, DECISIONS D-001…D-048, AUTHORING, INTERNALS, AUDIT, PROGRESS); the same-named .md files at the `PottsEcosystem/` root are stale copies. Prototype proving the core design: `PottsEcosystem/FusedCPM/`.

**Why:** cold compile of 60+ s from type-level expression trees, a 10-IR pipeline, and diverged repos and branches (the mains didn't co-load; 146 branches had unmerged commits). The user wants "the most stable performant base" and delegated the decisions to Claude.

**How to apply:**
- Every novel feature must survive (plan §3/§3.1) unless there is a stated SciML argument (§4).
- The frozen reference is the origin/main set (LocalMath 041b930, CorePotts 6ec7316, Potts 427dc2e2, PottsModels de97149, MakiePotts a8a025f). It was verified to load and pass the PottsModels tests.
- Phase 0 preservation is local only: `archive/*` tags plus `legacy/main` (= origin/main) in each repo, and patches plus the triage report in `.reconciliation-preservation/phase0-2026-09-29/`.
- 2026-09-29: the maintainer approved local cleanup. 223 merged or tagged branches were deleted, keeping `codex/native-act-leader-follower-potts`, which is dirty. Pushing anything, tags included, waits for the AUTONOMY §5 cut-over checklist.
- Related: [[potts-workflow-pitfalls]]

**Cut-over done early, 2026-10-01 (D-095, maintainer override of AUTONOMY §5).** The monorepo is now `main` of public GitHub `PraneethMerugu/Potts.jl`: PR #70, merge commit c6c6c149; the old main is still an ancestor. The `lib/` folders keep their SciML names, with no `.jl` suffix. CorePotts.jl, MakiePotts.jl and PottsModels.jl are archived with README pointers. Docs are deployed to the gh-pages branch at https://praneethmerugu.github.io/Potts.jl/. Force pushes are still forbidden.
