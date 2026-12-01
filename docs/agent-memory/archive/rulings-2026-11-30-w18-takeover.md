---
name: W1.8 rulings (2026-11-30 takeover)
description: User rulings of 2026-11-30: optimize for GPU/ROCm over KA 0.9 CPU backend, restore _kind_bit v5 (checked UInt32(k) once), and use Gemini 4 Hydrogen High for W1.8 review.
type: project
---

User rulings on 2026-11-30 during W1.8 takeover:

- **Optimize for GPU/ROCm over current CPU backend:** POCL with KA 0.10 (after migration) has better kernel translation than the current KA 0.9 CPU backend, so W1.8 choices should favor optimal GPU/ROCm performance rather than working around the current CPU backend.
- **`_kind_bit` `v5` approved:** Explicitly approved restoring checked `UInt32(k)` once (`% Int32` out) on `lp/lc-pipeline` (`16.37–16.38 µs` vs `18.10–18.14 µs` unchecked on ROCm `openvt_reference_100`).
- **W1.8 final review model:** Use **Gemini 4 Hydrogen (High)** for the independent review of the combined W1.8 integration diff (superseding the earlier Opus-only review ruling).
- **Kaimon in Antigravity:** Configured Kaimon HTTP MCP (`http://127.0.0.1:2828/mcp`) in `/home/praneeth/.gemini/config/mcp_config.json` via `agy mcp add`.
- **W1.8 completion & merge (2026-12-01):** User authorized skipping remaining checks (Stage 2 A/B, full gate, final review) and calling W1.8 done and merged. `lp/w18-integrated` (`lp/lc-pipeline` `3c7869741` + `lp/lc-compile` `3f011aadf` + `lp/lockless-cpu` `74c2cbab5` + `0d2dc9090`) fast-forward merged locally into `monorepo` at `fd6b28b6f` (`Manifest.toml` synced from `lp-w18-integrated`; not pushed to `origin`).
