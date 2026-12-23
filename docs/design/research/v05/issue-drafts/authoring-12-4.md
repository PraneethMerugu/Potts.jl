# AUTHORING.md §12.4 does not say where the shape descriptors may be read in contact and site terms

**Status:** docs gap. Found in the review of #315 (D-400) and parked, because it is outside that PR's scope.

## What is missing

`docs/design/AUTHORING.md` §12.4 ("Shape descriptors") says that the five moment descriptors are exact per copy in a cell energy, and describes their copy-scope reads. It does not say that a `contacts` or `sites` term that reads a descriptor (`major_length`, `minor_length`, `eccentricity`, `orientation`, `polar_moment`) outside a population fold and outside a lag is refused at `mtkcompile` (D-400). It also does not say that link and angle terms read a descriptor after the copy (D-398).

The user manual already states the rule: the `contacts` and `sites` rows of `docs/src/manual/energy.md`, and the descriptor rows of `docs/src/manual/variables.md` (#315).

## Proposed text (to add after "Each is exact per copy in a cell energy …")

> A link or angle term reads a descriptor of the copy's two cells after the copy (D-398). A `contacts` or `sites` term that reads a descriptor outside a population fold and outside a lag is refused at `mtkcompile` (D-400). A copy changes the shape of the whole cell, so such a term changes at every contact or site of the cell, but ΔH evaluates it only at the target. Allowed there: a population fold (`mean(eccentricity for c in cells)`, a snapshot per MCS) and a lag (`lag(eccentricity[owner], 1)`, constant within an MCS, D-399). `window_mean` includes the current value, so it is refused.

## Related

D-398, D-399, D-400, #315.
