---
name: case-insensitive-names
description: never let output paths differ only by case (bit us on the Mac; keep the habit on Linux so results stay portable)
metadata:
  type: feedback
---

On the old Mac (macOS, case-insensitive), paths that differ only in letter case are the same file or directory. On 2026-10-19 the RPE rung-6 runs
used `fr6_A_s1` / `A_s1.log` (option A) and `fr6_a_s1` / `a_s1.log` (uniform option a): the later runs overwrote
the earlier frames, logs and spectrum files, and a figure silently plotted the wrong model. A 2.5 h rerun followed.

**Why:** silent data loss and wrong figures, not an error.

**How to apply:** name run variants with distinct words (`heightA`, `uniformA`), never by case alone; check that an
output path does not already exist before launching parallel jobs. Related: [[wait-by-pid]].
