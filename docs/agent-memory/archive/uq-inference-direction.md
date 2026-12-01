---
name: uq-inference-direction
description: "User wants UQ + parameter inference built on the parameterizable counter RNG, SciML-style; research phase only as of 2026-10-02"
metadata:
  node_type: memory
  type: project
  originSessionId: d83976af-0b43-411f-bec9-3401e3e5e9ca
  modified: 2026-10-02T20:32:55.602Z
---

As of 2026-10-02 the user wants UQ and parameter-inference methods for Potts.jl users that exploit the event-addressed Philox RNG (`RNGAddress`) and the symbolic H/ΔH compiler. Open to ABC, differentiable-Hamiltonian hybrids, anything. SciML-inspired, integrate with the Julia ecosystem (EKP/CES, Pigeons, GlobalSensitivity, NeuralEstimators, SimulationBasedInference.jl) rather than rebuilding samplers.

**Why:** a distinctive feature for the Potts.jl paper and for users; competitor is FitMultiCell (Morpheus + pyABC).

**How to apply:** the request on 2026-10-02 was research only, so implement nothing unless asked. Prefer simulator-side primitives (seeded sim, partial RNG refresh, joint score, compiler-derived sufficient stats, pseudo-likelihood) over sampler code. Related: [[models-open-mechanism-families]], [[performance-over-exactness]].
