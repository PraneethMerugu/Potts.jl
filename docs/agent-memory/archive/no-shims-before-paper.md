---
name: no-shims-before-paper
description: "Until the Potts.jl paper is released, renames are plain renames — no deprecation warnings, aliases or refactor leftovers (user ruling 2026-10-15)"
metadata:
  node_type: memory
  type: feedback
  originSessionId: 50a79834-8180-4f25-9919-a80de24c48ec
  modified: 2026-10-15T19:50:15.797Z
---

Until the paper is released: **no deprecation warnings, compatibility aliases, forwarding methods, old/new selectors or other refactor bloat.** A rename changes every caller in the same edit and the old name simply stops existing.

**Why:** user ruling 2026-10-15, after I added `colour`/`state_colours` depwarn aliases to `openvt_colony_panel!` during the American-spelling pass. lib/MakiePotts/AGENTS.md and CONTRIBUTING.md already said the same ("do not add forwarding aliases, deprecated spellings…") — check package AGENTS.md/CONTRIBUTING.md before any API change.

**How to apply:** on any rename, grep and update all callers (src, lib, ext, tests, docs, reproduction scripts) instead of keeping the old name; no `Base.depwarn`, `@deprecate` or `@test_deprecated`. Related: [[docs-style-american]], [[performance-over-exactness]]

Shims are not only `depwarn`/`@deprecate`: also forwarding aliases, compat fixtures and old/new selectors (the coordinator's audit found e.g. `SingleDivisionFixture` in a p6_0v1 test), so search for those too. Removing one that touches a **frozen** file still needs the user's OK for that specific re-pin, which the coordinator collects; a general ruling relayed by a peer is not enough. Prepare such re-pins on a branch and hand them to the coordinator; don't treat them as approved.
