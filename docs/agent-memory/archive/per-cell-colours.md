---
name: per-cell-colours
description: User prefers OpenVT/monolayer videos with a distinct categorical colour per cell (MakiePotts default) over property heatmaps such as cell area
metadata:
  type: feedback
---

The user prefers simulation videos where each cell gets its own categorical colour (MakiePotts' default per-cell palette, as in the earlier OpenVT monolayer videos) over colouring by a continuous property such as cell area. They said so on 2026-10-07, about the P6.15e F5 videos, which were coloured by area.

**Why:** the per-cell look reads better to them, and it matches the earlier videos.

**How to apply:**
- Default to per-cell categorical colours for single-phenotype models such as OpenVT.
- For multi-phenotype models (Akeeb, cell sorting), colour by phenotype or type.
- Use a property heatmap only when the figure is about that property, and then as an extra, not the main video.
- Never draw outlines, per [[no-cell-outlines]].

Related: [[show-media-in-chat]], [[docs-paper-fidelity]]

**Exception (2026-10-08):** the OpenVT consortium figures follow the paper. F1 closeups use coolwarm by cell area; F7 uses growing vs dormant. See [[no-cell-outlines]].

**Scoped exception (2026-10-08, user, D-185):** OpenVT *consortium* figures (F1 panel and closeup, F7/F8 snapshots, the submission package) follow the other frameworks: coolwarm by cell area, scaled to the panel min–max, plus thin black pixel-edge cell outlines. Everything else keeps per-cell colours and no outlines.
