#!/bin/bash
# One paired A/B (D-171, D-242) by hand on rocm-pc:
#
#   ab.sh <base-dir> <cand-dir> <cases> <cpu|rocm> [ab.jl options]
#
# Runs benchmark/ab.jl of the candidate checkout with ab.lock held exclusively: it starts when
# every julia-scoped.sh and Kaimon test run has ended, and new ones wait until it ends. ab.jl
# itself waits for CI jobs and other GPU clients, pins the timed processes and caps their
# memory. The exit code is ab.jl's: 0 pass, 1 regression, 2 unreadable, 3 disturbed, 4 error.
set -eu
[ $# -ge 4 ] || { sed -n '2,4p' "$0" >&2; exit 64; }
# 4 (error), not 1: exit code 1 means a regression
base=$(cd "$1" && pwd) || exit 4
cand=$(cd "$2" && pwd) || exit 4
shift 2
export PATH=$HOME/.juliaup/bin:$PATH
unset HSA_OVERRIDE_GFX_VERSION
cd "$cand"
exec 9>> "${POTTS_AB_LOCK:-$HOME/potts-queue/ab.lock}" || exit 4
flock -n 9 || {
    echo "ab: waiting for the scoped Julia runs or another A/B to end" >&2
    flock 9 || exit 4
}
exec julia benchmark/ab.jl "$base" "$cand" "$@"
