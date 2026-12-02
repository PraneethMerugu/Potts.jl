#!/bin/bash
# Julia for the Kaimon MCP server (julia_bin of every project in ~/.config/kaimon/projects.json;
# user approval 2026-11-23). Kaimon starts two kinds of process with it:
#
# - REPL sessions (start_session): their own 40G scope, named kaimon-session-<pid>.scope, the
#   same limits as julia-scoped.sh. The name keeps an idle session out of ab.sh's wait for
#   scoped Julia runs (it counts run-*.scope units), so a REPL left open does not block A/Bs.
#   Agents must not run work in a session during an A/B window.
# - Test runs (the run_tests tool): Kaimon's runner script, kaimon_test_runner_<pid>.jl, is in
#   the arguments. Such a run waits while an A/B window is open (a pueue `ab` task running),
#   while CI needs this PC (a job here, or a run queued or in progress; ci-busy.sh), and while a gate or suite runs (a
#   pueue `suites` task running, or a gate-parallel.sh started by hand: process name
#   gate-parallel.s). Then it runs on the gate cores (0-11/16-27) in potts-gates.slice, each
#   Julia in its own 40G scope, like a gate lane.
#
# The waiting message goes to stdout, so it is in the run's output; Kaimon's check_tests does not
# show it while the run waits (it shows only "0 testsets done").
set -u
P="$HOME/.local/bin/pueue"
JULIA="$HOME/potts-queue/julia-scoped.sh"

test_run=0
for a in "$@"; do
    case $a in */kaimon_test_runner_*.jl) test_run=1 ;; esac
done
[ "$test_run" = 1 ] || exec systemd-run --user --scope -q --unit="kaimon-session-$$" \
    -p MemoryMax="${POTTS_MEMMAX:-40G}" -p CPUWeight="${POTTS_CPUWEIGHT:-100}" \
    "${POTTS_JULIA_BIN:-$HOME/.juliaup/bin/julia}" "$@"

. "$HOME/potts-queue/ci-busy.sh"
group_running() { # pueue group
    "$P" status --group "$1" --json 2>/dev/null |
        jq -e '[.tasks[] | select(.group == "'"$1"'") | select(.status | if type == "object" then has("Running") else . == "Running" end)] | length > 0' > /dev/null
}
busy() {
    if group_running ab; then echo "an A/B window (pueue group ab)"
    elif ci_busy; then echo "CI (a job here, or a run queued or in progress)"
    elif group_running suites; then echo "a gate or suite (pueue group suites)"
    elif pgrep -x gate-parallel.s > /dev/null; then echo "a gate (gate-parallel.sh)"
    fi
}
last=""
while reason=$(busy) && [ -n "$reason" ]; do
    [ "$reason" != "$last" ] && echo "kaimon-julia: waiting for $reason to end ($(date +%H:%M))"
    last=$reason
    sleep "${KAIMON_JULIA_POLL:-30}"
done
[ -n "$last" ] && echo "kaimon-julia: starting the test run ($(date +%H:%M))"
export POTTS_SLICE=potts-gates.slice
export OPENVT_PACKAGE_BULK="${OPENVT_PACKAGE_BULK:-$HOME/potts-ci/openvt-bulk}"
unset HSA_OVERRIDE_GFX_VERSION
exec taskset -c 0-11,16-27 "$JULIA" "$@"
