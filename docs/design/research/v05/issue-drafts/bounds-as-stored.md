# Float32 values are compared exactly with Float64 bounds (run-time leak check, LatticePDE writes, parameter bounds)

## Problem

Declared bounds are stored as `Float64` (`bounds = (Float64(lo), Float64(hi))`). Several checks
compare a `Float32` value with them exactly, in `Float64`. A `Float32` value at a bound that
is not exact in `Float32` is then "outside": `0.3f0` is 0.30000001192…, above 0.3. All of
these are on main (00d6f817c); #313 (D-401) fixed only the build check of a field's start
(`_check_field_bounds`, compared in the field's storage type).

Sites:

1. **CPU leak check** (lib/LatticeFields/src/problems/group.jl, `_outside(a::Array, lo, hi)`
   about line 1869, and `_leak_warn` about line 1885). The device method of `_outside`
   (about line 1876) converts the bounds to `eltype(a)`; the CPU method does not. So a
   `Float32` field resting at `0.3f0` with `bounds = (0, 0.3)` and a coefficient that reads
   the interval (`DivKGrad(:harmonic)(c, c)`) warns "left its declared bounds" after the
   first window and ends `ReturnCode.Unstable` under `ExplicitEuler` on the CPU, while a
   device run goes on. The build accepts the start (D-401), so build and run disagree.
2. **LatticePDE state writes** (lib/LatticeFields/src/problems/problem.jl,
   `check_declared_state`, about line 2505): `integ[c] = v`, `remake(prob; u0)` and
   `reinit!` compare `primal(v)` with `lo`/`hi` in `Float64`, so a write of `0.3f0` is
   refused, and a write of the `Float64` value 0.3 into a `Float32` state is accepted.
3. **Parameter bounds, Potts** (src/vocabulary.jl, `_check_bounds`, about line 327, through
   `_param_value` and `SciMLStructures.replace`): the parameter value is already in `T`, so
   `cb = 0.3, [bounds = (0, 0.3)]` is refused at the build of a `Float32` problem.
4. **Parameter bounds, LatticeFields** (lib/LatticeFields/src/problems/inputs.jl,
   `check_bounds(p, index)`, about line 761): the same exact comparison. Whether it bites
   depends on whether `p` holds the raw or the stored values on each route.

A related case: a field with `lattice_storage = Float64` in a `Float32` problem that
starts at `:c => cb` (`cb = 0.3`, `bounds = (0, 0.3)`) holds `Float64(0.3f0)` since D-401,
and is refused at the build. Main accepted it at the build (raw value). Comparing in the
storage type keeps it refused, and the run's check, which compares that `Float64` array in
`Float64`, agrees. `:c => 0.3` starts it at the bound.

## Proposed fix

Compare each value in the type it is stored in, with the bounds converted to that type
(`S(lo) ≤ v ≤ S(hi)`), as the device leak check already does. `Float64` problems are
unchanged. The leak check is a host-side check after each window, outside the generated
code: two conversions, no allocation.

## Work so far

Branch `fix/bounds-as-stored` (2be3f67f5, from #313's 3513fc172; pushed as a backup, not a
PR, NOT RUN) has the four fixes and these tests:

- test/fields_bounds_roles_tests.jl, "a field is checked against its bounds as stored
  (D-401)": a Potts field resting at `cb = 0.3` with `bounds = (0, 0.3)` and
  `DivKGrad(:harmonic)(c, c)`, built, remade and solved in `Float32` and `Float64`; the
  `lattice_storage = Float64` refusal and the `:c => 0.3` route.
- lib/LatticePDE/test/bounds_tests.jl, "bounds: a Float32 field at its bound, as stored": a
  LatticePDE field and a parameter `fqb = 0.3 [bounds = (0, 0.3)]` at the bound; the solve
  with no warning, `integ[c] = 0.3f0`, `reinit!`, `remake(; u0)` and `remake(; p)`; a write
  above the bound still refused.
- test/random_defaults_tests.jl: `c0 = 0.73, [bounds = (0, 0.73)]` in the D-401 model
  (`0.73f0` rounds up).

The branch also carries #313's round-2 test edits and comment nits. Rebase it onto main
after #313 merges, keeping only the bounds commit's parts. To do: failing-first on main for
each test, targeted fresh runs (root `Potts` profile and the LatticePDE `core` profile),
Runic. The docs wording (variables.md `bounds` bullet, parameters.md "compared as stored")
and a D-entry, or an amendment of D-401, need the maintainer's approval.
