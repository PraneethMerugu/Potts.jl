#!/bin/bash
# Julia for the Kaimon MCP server (julia_bin of every project in ~/.config/kaimon/projects.json;
# user approval 2026-11-23). Kaimon starts two kinds of process with it:
#
# - REPL sessions (start_session): their own 40G scope, named kaimon-session-<pid>.scope, the
#   same limits as julia-scoped.sh. The name keeps an idle session out of ab.sh's wait for
#   scoped Julia runs (it counts run-*.scope units), so a REPL left open does not block A/Bs.
#   Agents must not run work in a session during an A/B window.
# - Test runs (the run_tests tool; Kaimon 2.17 sets KAIMON_TEST_RUN_ID and
#   KAIMON_TEST_PROFILE, the profile of kaimon.toml, which names the test group). A run waits
#   while an A/B window is open, while CI needs this PC and while a pueue `suites` task runs
#   (potts-wait.sh). Then it takes gate.lock: shared for a test run, exclusive for the gate
#   (profile Gate), so a gate and other test runs never overlap. It never waits while it
#   holds the lock (wait_and_lock). It runs on the gate cores
#   (0-11/16-27) in potts-gates.slice, in its own 40G scope. A gate's lanes each get their
#   own cores and scope (lane-julia.sh, POTTS_LANE_CPUS).
#
# The waiting message goes to stdout, so it is in the run's output; Kaimon's check_tests does not
# show it while the run waits (it shows only "0 testsets done").
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
# HIP reads the hardware queue count when AMDGPU loads: 8 lets 8 device ensemble trajectories
# run at once (4 by default; D-407)
export GPU_MAX_HW_QUEUES="${GPU_MAX_HW_QUEUES:-8}"

[ -n "${KAIMON_TEST_RUN_ID:-}" ] || exec systemd-run --user --scope -q \
    --unit="kaimon-session-$$" -p MemoryMax="${POTTS_MEMMAX:-40G}" \
    -p CPUWeight="${POTTS_CPUWEIGHT:-100}" "${POTTS_JULIA_BIN:-$HOME/.juliaup/bin/julia}" "$@"

. "$HERE/potts-wait.sh"
profile=${KAIMON_TEST_PROFILE:-}
echo "kaimon-julia: test run $KAIMON_TEST_RUN_ID, profile ${profile:-(the [test] default)}"
mode=shared
[ "$profile" = Gate ] && mode=exclusive
wait_and_lock "$mode" kaimon-julia suites
if [ "$profile" = Gate ]; then
    export POTTS_LANE_JULIA="$HERE/lane-julia.sh" POTTS_LANE_CPUS="$POTTS_GATE_CPUS"
fi
export POTTS_SLICE=potts-gates.slice
unset HSA_OVERRIDE_GFX_VERSION POTTS_SCOPE_PROPS POTTS_SCOPE_TIMEOUT
exec taskset -c 0-11,16-27 "$HERE/julia-scoped.sh" "$@"
