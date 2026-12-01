---
name: immutable-releases
description: GitHub releases on PraneethMerugu/Potts.jl are immutable once published — assets cannot be replaced; any fix means a new release tag
metadata:
  node_type: memory
  type: reference
  originSessionId: 00b71228-ec8f-4fd3-92d7-7f364902f36b
  modified: 2026-10-12T20:20:59.128Z
---

Releases on PraneethMerugu/Potts.jl are immutable after publishing: `gh release upload --clobber` fails with HTTP 422 "Cannot delete asset from an immutable release". Found 2026-10-12 when swapping the OpenVT core zip; the fix was a new release `openvt-monolayer-submission-2026-10-12b` (current OpenVT submission link, D-229).

**How to apply:** before offering to "update a release in place", plan for a new tag instead (e.g. suffix `b`), and verify every asset's sha256 before publishing, since mistakes can't be patched. `gh release create` with files attached works (it uploads to a draft, then publishes). Ask the user before creating, as for any release. Related: [[openvt-monolayer-benchmark]], [[full-run-artifacts]].
