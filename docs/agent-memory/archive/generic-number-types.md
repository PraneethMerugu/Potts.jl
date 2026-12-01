---
name: generic-number-types
description: User 2026-10-16: users must easily choose number types throughout a simulation (Duals, mixed precision, BigFloat…) for later SciML work
metadata:
  type: project
---
User, 2026-10-16: "a user should be able to easily define different types thru the simulation. this is important for later sciml endeavors."

Read as number types per role (state storage, compute, solver, parameters, time, CPM energies), promoted SciML-style from u0/p so `remake(prob; p = Dual.(p))` + ForwardDiff/Turing work, plus mixed precision (Float32 GPU storage, Float64 solves). Design addendum: research/field-compiler/pass5/P5-number-types.md. If the user meant cell types, correct this memory.

**How to apply:** no hard-coded Float32/Float64 in emitted bodies, buffers or structs; prefer inference from u0/p/tspan over new keywords; test a types × backends matrix. Related: [[uq-inference-direction]], [[field-compiler-cutover]].
