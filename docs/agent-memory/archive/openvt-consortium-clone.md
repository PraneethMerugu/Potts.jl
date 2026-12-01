---
name: openvt-consortium-clone
description: Consortium data repo G (gitlab rvet/monolayergrowth @54f375f) scratch-cloned on the PC only at ~/openvt/monolayergrowth; never in git
metadata:
  type: reference
---

On 2026-10-07 the user approved a scratch clone of the OpenVT consortium data repo, on the PC only: `praneeth@100.107.82.114:~/openvt/monolayergrowth`. It is at commit 54f375f, holds 1.8 GB, and was cloned with `GIT_LFS_SKIP_SMUDGE=1`, so no LFS objects were fetched.

- Agents read it via `OPENVT_MONOLAYER_REPO=$HOME/openvt/monolayergrowth` (D-148).
- Never copy G files into the monorepo.
- There is no Mac copy: the user chose PC-only over cloning on both machines.

Related: [[openvt-monolayer-benchmark]], [[full-run-pc]]

**Publishing.** On 2026-10-07 the user approved making the P6.15e comparison against G public in Potts.jl: the fig5 TST row and a small table of G-derived statistics (D-168). Raw G files and histograms still stay out of git.
