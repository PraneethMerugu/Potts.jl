---
name: full-run-artifacts
description: "FULL reproduction runs are offline/by hand; commit verdicts, per-save TSV and provenance to reproductions/data/NN/, video as release asset or LFS"
metadata:
  node_type: memory
  type: feedback
  originSessionId: 00b71228-ec8f-4fd3-92d7-7f364902f36b
  modified: 2026-10-05T19:57:30.195Z
---

Full reproduction runs (`POTTS_FULL_REPRODUCTION=true`) stay offline: run by hand on an idle machine, never in CI. After each one, commit to `lib/PottsModels/reproductions/data/NN/`:
- the verdict table;
- the per-save time series as TSV;
- a provenance file with commit, seeds, threads and wall time.

Put the video in a GitHub release asset or LFS, and link it from the docs page. This applies to all reproductions.

**Why:** the maintainer said so on 2026-10-05, after the P6.1d/P6.1f cell-sorting runs. The executed page alone is not a durable record.

**How to apply:** because the frozen page cannot be edited to export, append a hidden export chunk through Literate's `preprocess` in the run wrapper. It runs in the page's module and can read `targets`, the ensemble arrays and similar. The P6.1f wrapper `PottsWorktrees/p6-1f-out/run.jl` is the template. Write `provenance.toml` after the run so it includes the wall time. See [[reproduction-tutorials-goal]] and [[docs-paper-fidelity]].

**Release.** Videos go on the GitHub pre-release `reproductions-2026-10` of PraneethMerugu/Potts.jl, named `NN_<page>_full-<date>_replicate<k>.mp4`. Add to it with `gh release upload reproductions-2026-10 <file>`. The maintainer approved release-asset uploads on 2026-10-06, but ask again before creating a new release.

**Update 2026-10-07, video hosting.** GitHub releases on this repo are *immutable* once published: their assets can't be added, replaced or deleted. Rules (maintainer ruling):
- **Each batch gets a new pre-release** named `reproductions-YYYY-MM-DD`. Create it as a draft, upload the videos, then publish. There is standing approval to create these pre-releases for reproduction and paper-run videos.
- **The old outlined 09 video** stays on `reproductions-2026-10`, unlinked. Don't delete that release.
- **2026-10-07 batch:** `reproductions-2026-10-07`, holding the outline-free 09 FULL replicate 1.
- **Uploads go through the coordinator only.** Agents report video paths, and the coordinator uploads them.
