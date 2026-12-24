#!/usr/bin/env bash
# Rename the root package in a lock from before D-411 (Potts -> PottsDynamics).
#
#     bash .github/ci/lock_rename.sh Manifest.toml
#
# The package keeps its UUID, and `Pkg.resolve` keeps the name of an entry that it finds by
# UUID. So a Manifest from before the rename still says `Potts` after a resolve, and
# `using PottsDynamics` finds no package in the test environments. Run this on the Manifest,
# then `Pkg.resolve()`. It changes no version, and nothing in a Manifest with the new name.
# Delete it, and its calls, when every saved lock has the new name.
set -euo pipefail
[ -f "$1" ] || exit 0
sed -i -E 's/^( *\[+deps\.)Potts([].])/\1PottsDynamics\2/; /^ *deps = \[/s/"Potts"/"PottsDynamics"/g' "$1"
