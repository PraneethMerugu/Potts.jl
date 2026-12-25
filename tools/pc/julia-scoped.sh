#!/bin/bash
# Julia in its own systemd user scope: at most 40G of memory (POTTS_MEMMAX) and no swap.
# Takes Julia's arguments. Every direct Julia run on rocm-pc goes through it (D-248):
#
#   timeout -s KILL <secs> ~/potts-queue/julia-scoped.sh --project=test test/runtests.jl
#
# The run holds ab.lock shared until its last process ends. An A/B (ab.sh, nightly-bench.sh)
# holds it exclusively, so an A/B waits for these runs, and a run that starts during an A/B
# waits here; `timeout` counts that wait. POTTS_SLICE puts the scope in a systemd slice.
set -u
exec 9>> "${POTTS_AB_LOCK:-$HOME/potts-queue/ab.lock}" || exit 1    # never run without the lock
flock -ns 9 || {
    echo "julia-scoped: waiting for an A/B to end (ab.lock)" >&2
    flock -s 9 || exit 1
}
exec systemd-run --user --scope -q ${POTTS_SLICE:+--slice="$POTTS_SLICE"} \
    -p MemoryMax="${POTTS_MEMMAX:-40G}" -p MemorySwapMax=0 "$HOME/.juliaup/bin/julia" "$@"
