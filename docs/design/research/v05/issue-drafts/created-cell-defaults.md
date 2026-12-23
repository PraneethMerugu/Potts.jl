# Created cells take their defaults in `T`, built cells in `Float64` math (D-401 follow-up)

## Problem

D-401 (#313) evaluates every initial value of a built state in `Float64`: the problem's
parameter values (rounded once to `T`, D-117) are widened to `Float64`, the default is
computed in `Float64`, and the result is rounded once to the storage type.

A cell made during a run (`@create`, `@convert_sites`) takes its declared defaults in the
run's kernels instead. `_cell_default_inits` (src/codegen.jl, about lines 3483-3523)
lowers each default with `LowerEnv(T, :cell, …)`, so in a `Float32` problem:

- a literal becomes `T`: `0.1 * c0` is `0.1f0 * p.c0`, where a built cell gets
  `Float32(0.1 * Float64(p.c0))`;
- arithmetic among parameters and integers runs in `Float32` (`c0 / 11`, `1 - a0 - b0`,
  `exp(c0)`), where a built cell computes it in `Float64` and rounds once.

So a created cell and a built cell with the same kind can start from different values, in
the last bits (more where the default cancels, such as `1 - a0 - b0` with `a0 + b0` near
1). `Float64` problems agree.

## Example

```julia
@parameters a0 = 0.239
@variables lit(cell) = 0.1 * a0
```

In a `Float32` problem, a built cell has `lit = 0.023899999f0` (`Float32(0.1 *
Float64(0.239f0))`), and a created cell has `0.0239f0` (`0.1f0 * 0.239f0`), one ulp
apart (checked in Julia 1.13.4).

## Options

1. Compute the defaults in the kernel in `Float64` from the `Float32` parameters, then
   round once. This needs `Float64` in device code, which Metal does not have (CLAUDE.md
   code rules), so it does not work on every backend.
2. Precompute each created-cell default per kind on the host when the problem is built
   (`Float64` math, rounded once to `T`) and pass the per-kind values in `p` or the
   context. This works for defaults that read only parameters and `kind`. Defaults that
   read the cell's own state or draw `rand()` (already refused with `@create`) need the
   kernel path.
3. Document the difference (current state, variables.md) and keep it.

The u0 of built states is not affected; only cells created during a run are.

## Scope

- variables.md already lists this difference (#313).
- A test: a `Float32` model with `@create` and a default `0.1 * a0`; compare the created
  cell's value with a built cell's.
