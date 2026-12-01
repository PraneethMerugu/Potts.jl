---
name: coarse-fold-domain-intersection
description: A coarse node folds only over free children that are also in the domain; the mask and the domain are separate exclusions (2026-11-12 user ruling)
type: feedback
---

The fine-to-coarse fold's support is `free ∩ in-domain`. Ruled by the user 2026-11-12 during F4-15b, choice "intersect".

- If no in-domain child is free, the support is the whole in-domain set (the mean over in-domain children), the same shape as the all-free rule that returns the whole mean. No free data means no fraction.
- A node with no in-domain children is not owned and gets no coarse value.
- A child outside the domain never contributes to an in-domain node's value, whatever its mask state.

Why: the mask is a per-site modelling choice; the domain is where the equation is defined. Before the ruling the free count ran over the whole block, so an in-domain node whose in-domain children were all masked took the mean of its out-of-domain siblings, and its coarse value came entirely from sites the PDE is not solved on. The twin in `lib/LatticePDE/test/coarse.jl` reproduced the same choice, so only a hand-computed non-twin test can see it.

Implementation: `held = pred | !indomain`, so `nfree` counts over `free ∩ in-domain`. Recorded as D-F4-15b.

Related, deferred on the same day: the fine-reading `DivKGrad` blending twin cannot be built on the LatticePDE `PDESystem` front end (`DivKGrad(:harmonic)(K, c)` is symbolic-only there), so it needs the A front end and is tracked as open work, not as a placeholder test.
