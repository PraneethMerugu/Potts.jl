---
name: refreeze-auto-d250
description: D-250 — only re-pins of declared String pins skip the per-edit OK (user narrowed it 2026-10-14); a general Julia test analyser failed two reviews
metadata:
  type: project
---
The user approved D-250 on 2026-10-14 ("Approve, with P60BK2_IR pinned"). Re-freezes that `tools/frozen_diff.jl` classifies AUTO (prose wording, additions only, declared pins) skip the per-edit OK, but still need a reviewer APPROVE, a DECISIONS entry quoting the output, and a 24 h veto in the coordinator's report. Then, after round 2 also failed (allowlist still had 4 HIGH false AUTOs), the user chose "Re-pins only": AUTO only for String literals in consts declared in frozen.toml pins at the base, judged by the base's copy of the tool. In effect: merged and pushed 2026-10-14 (origin/monorepo fd7abb33). It is not in effect until that APPROVEs and the change is pushed.

**Why:** the measured approval waits had a median of 10 min, but tails of 79–116 min. The first version (a denylist) had 20+ false AUTOs, so the classifier must stay an allowlist.
**How to apply:** do not try to re-widen AUTO to wording or additions; two adversarial rounds showed a safe general analyser is not achievable. Target, tolerance, seed and run-length changes, assertion fixes and output fingerprints always go to the maintainer. Never widen the allowlist without a new review. Related: [[ordinary-tests-over-parity]].
