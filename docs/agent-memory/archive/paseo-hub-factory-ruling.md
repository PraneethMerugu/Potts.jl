---
name: Paseo Hub factory Option A & Tailscale Funnel
description: Committed 2026-11-30 architecture: Option A (GitHub main/Issues/PRs + 1 Discord server + Paseo Hub, no Beads), SciML memory/QA refactor, permanent work-type layout, Tailscale Funnel + GitHub OAuth/App on rocm-pc.
type: project
---

Committed user ruling (2026-11-30) for the lifetime Potts.jl asynchronous software factory:

- **Option A committed:** GitHub (`main`) Issues/Milestones/PR labels as the single live task state machine (no Beads alongside GitHub Issues), paired with **1 Discord server** (permanent work-type channels: `#engine`, `#models` Forum, `#bugs-ci`, `#compute-ops`; GitHub Milestones for waves/releases) and versioned `.paseo/triggers/*.yml`.
- **Reconcile back to `main`:** After W1.8 lands on `monorepo`, reconcile/merge `monorepo` back to `main` (updating `.github/workflows/`, `CONTRIBUTING.md`, `CLAUDE.md`, and runner refs) so Hub/CI/lab contributors target `main`.
- **SciML-aligned memory & constant-size hygiene:** After W1.8, run the 3-agent refactor (`ARCHIVE` / `AUTOMATE` / `ACTIVE`) moving active memory in-repo (`docs/agent-memory/` ≤ ~25 entries), promoting enforceable rules into `qa`/CI/`tools/` wrappers (`pueue` + `MemoryMax 24G` + shared quiet-window lock + worktree cleanup), and compacting memory at every Milestone close.
- **Self-host Paseo Hub on `rocm-pc` via Tailscale Funnel (`/usr/bin/tailscale` `1.104.5`):**
  1. Enable MagicDNS, HTTPS certificates, and Funnel (`nodeAttrs` with `funnel`) in Tailscale admin console; run `tailscale funnel --bg 3000`.
  2. Set `PASEO_HUB_APP_URL=https://<machine>.<tailnet>.ts.net`, `PASEO_HUB_TRUSTED_CLIENT_IP_HEADER=x-forwarded-for`, and restricted `PASEO_REGISTRATION_MODE` **before** configuring GitHub OAuth, **Apps → GitHub**, and **Apps → Discord** (**Message Content Intent** enabled).
  3. **Identity separation:** Dedicated **GitHub OAuth App** for user login; separate self-owned **GitHub App** (`[bot]` PRs/commits) for repo triggers/webhooks (never a separate bot GitHub user account).
- **Execution & scaling:** Parallel isolated worktrees with centralized model tiers (`fast`/`coder`/`reviewer`), ≤ 2 autonomous fix retries → `needs-human`, human merge gates on `main`, `pueue` on `rocm-pc` (and later `mac-studio` 128 GB Metal, 3 lab laptops, GSU ARCTIC `sbatch` Slurm, and tagged downstream study repos via `TagBot`).
