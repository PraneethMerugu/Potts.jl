---
name: no-backcompat-shims
description: "Remove back-compat/migration shims (deprecated aliases, legacy forms, old-checkpoint conversions, test-only fixture models); breaking changes OK if propagated before the paper"
metadata:
  node_type: memory
  type: feedback
  originSessionId: 00b71228-ec8f-4fd3-92d7-7f364902f36b
  modified: 2026-10-15T19:53:20.476Z
---

User ruling 2026-10-15: "we should be removing these 'migration' fixtures and code from our library entirely. we can make breaking changes as long as they are propagated until the paper is released." Clarified as back-compat shims: deprecated aliases (e.g. D-249's `colour`/`state_colours` keywords), legacy forms (D-090 legacy A/B), old-checkpoint conversions (D-245 serial drop/warn), test-only fixture models such as `SingleDivisionFixture`.

**Why:** pre-paper, the API is not stable; compatibility code is dead weight and keeps frozen tests coupled to old forms.

**How to apply:** don't add new deprecation aliases or compat paths — make the breaking change and update every caller, test and doc in the same change. Removing existing shims touches frozen tests, so batch the re-freezes and still get the user's explicit OK for them ([[push-on-review]] does not cover frozen edits). The user declined adding a FortunaMigration builder to p6_0v1_device_lifecycle.jl on its own; fold that question into the shim-removal re-freeze batch.
