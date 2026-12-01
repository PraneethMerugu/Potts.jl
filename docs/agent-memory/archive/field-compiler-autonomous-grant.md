---
name: field-compiler-autonomous-grant
description: "User grant 2026-10-16: autonomously build the field-compiler cutover branch until 2026-10-17 23:00; scope and limits of that grant"
metadata:
  type: feedback
---

On 2026-10-16 the user said: "autonomously build this branch until we have an impeccable library. u have free choice on the best name. i will not be able to approve any questions until tmrw at 11PM, but u have free reign and choice until then".

**Covered by the grant:**
- every technical choice;
- names;
- the nine C0 decisions. Take the recommendations and record each as a provisional D-entry on the branch, marked "taken under the 2026-10-16 grant, awaiting confirmation".

**Not covered by the grant** (still needs an explicit OK at 23:00):
- pushing or merging to origin/monorepo, main or releases (the branch stays local);
- deploys and publishing;
- folding frozen-test edits into history. Prepare list A as a separate labeled commit series plus `expected-frozen-diffs.toml`.

**MTK friction:** stop that line, log it with options in the handoff, take the most reversible option, and continue with independent work.

**Why:** the grant is broad but sits on top of standing rules (push-on-review excludes main; frozen edits need an OK; CLAUDE.md says feature branches stay local).

**How to apply:**
- The worktree is `PottsWorktrees/lattice-pde`, on branch `feat/lattice-pde`.
- Keep `HANDOFF.md` at the worktree root, updated after every commit, with four lists: decisions taken, friction hit, frozen diffs awaiting OK, what remains.

Related: [[field-compiler-cutover]], [[push-on-review]], [[stop-on-mtk-friction]].

**Extended 2026-10-17 ~23:15:** the user extended the grant overnight on the same terms (one agent at a time, no push or merge, PC only) to finish C9 (R1 fixes, drop PottsCatalystExt) and then C10. Same evening the user OK'd every then-pending item (list-A refreezes incl. p6_0g:632, C4 80/16/3, D-256…D-265/D-C7a/D-C7b/D-C8, PG-11 caveat, per-MCS residual) and ruled **drop PottsCatalystExt** (Ghostscript_jll is AGPL).

**2026-10-19:** user approved the D-C9 items 1–9 and the D-C9-R1 refreeze fa383e57 ("i approve all those things"). PC kill policy: timeout + 24G cap stays the rule ([[pc-kill-policy]]).
