---
name: docs-style-american
description: "Docs follow docs/design/STYLE.md (STE writing rules, no dictionary); American spelling everywhere (user ruling 2026-10-14)"
metadata:
  node_type: memory
  type: feedback
  originSessionId: 50a79834-8180-4f25-9919-a80de24c48ec
  modified: 2026-10-14T17:54:17.748Z
---

Docs prose, docstrings and comments use **American spelling** (neighbor, color, center, modeling, -ize), user ruling 2026-10-14. British only inside quoted titles/direct quotes. Writing rules and the terminology glossary live in `PottsMonorepo/docs/design/STYLE.md` (ASD-STE100 writing rules by page tier; the STE dictionary was deliberately not adopted).

**Why:** user asked for STE-style docs and chose American "all around", overriding the earlier British prose.

**How to apply:** new prose follows STYLE.md tiers; paper pages keep the paper's terms but still American spelling. Existing British identifiers are renamed outright with all callers, no deprecation (see [[no-shims-before-paper]]). Related: [[docs-paper-fidelity]], [[model-pages-digestible]]
