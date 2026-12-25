#!/bin/bash
# The Julia of the Kaimon MCP server (julia_bin in ~/.config/kaimon/projects.json, written by
# kaimon-register.sh). Kaimon starts two kinds of process with it:
#
# - a REPL session (start_session): a 40G scope. It does not hold ab.lock, because an idle
#   session must not block an A/B. Run nothing in a session during an A/B.
# - a test run (run_tests sets KAIMON_TEST_RUN_ID): waits while a CI job runs on this PC,
#   then runs through julia-scoped.sh, which also waits for an A/B. It is pinned off the
#   benchmark cores 12-15 (28-31). All test runs share the memory cap of potts-gates.slice.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
# HIP reads the hardware queue count when AMDGPU loads (4 by default; D-407)
export GPU_MAX_HW_QUEUES="${GPU_MAX_HW_QUEUES:-8}"
unset HSA_OVERRIDE_GFX_VERSION

[ -n "${KAIMON_TEST_RUN_ID:-}" ] || exec systemd-run --user --scope -q \
    -p MemoryMax="${POTTS_MEMMAX:-40G}" -p MemorySwapMax=0 "$HOME/.juliaup/bin/julia" "$@"

if pgrep -x Runner.Worker > /dev/null; then
    echo "kaimon-julia: waiting for a CI job on this PC to end ($(date +%H:%M))"
    while pgrep -x Runner.Worker > /dev/null; do sleep 30; done
fi
POTTS_SLICE=potts-gates.slice exec taskset -c 0-11,16-27 "$HERE/julia-scoped.sh" "$@"
