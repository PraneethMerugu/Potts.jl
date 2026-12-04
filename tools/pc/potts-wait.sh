# Sourced by kaimon-julia.sh and gate.sh: the waits of a test run on this PC and the gate lock.
#
# - wait_quiet <who> [suites]: wait while an A/B window is open (a pueue `ab` task running) or
#   CI needs this PC (ci-busy.sh), and, with `suites`, while a pueue `suites` task runs.
# - gate_lock shared|exclusive <who>: hold ~/potts-queue/gate.lock (POTTS_GATE_LOCK) on fd 9.
#   A gate (GROUP=Gate) holds it exclusively and every other Kaimon test run shares it, so a
#   gate never starts beside a test run and no test run starts beside a gate. The lock is
#   inherited across `exec` and by every child, and ends when the last of them ends.
# - wait_and_lock shared|exclusive <who> [suites]: wait_quiet, then gate_lock, then check the
#   waits again. It never waits while it holds the lock: when something is busy again, it
#   releases the lock and starts over. A wait under the lock can deadlock. A queued gate.sh
#   is a running `suites` task that waits in gate_lock, so a run that holds the lock and
#   waits for `suites` to end waits for that gate, and the gate waits for its lock.
#
# POTTS_GATE_CPUS: the gate's slots, one physical-core pair and its SMT siblings each. The
# first `max_lanes` (5) of them are used; a lane takes the first free one and frees it when
# it ends (test/README.md). Cores 12-15/28-31 stay free.
POTTS_PUEUE="$HOME/.local/bin/pueue"
POTTS_GATE_CPUS=${POTTS_GATE_CPUS:-"6-7,22-23;10-11,26-27;8-9,24-25;0-1,16-17;2-3,18-19;4-5,20-21"}
. "$(dirname "${BASH_SOURCE[0]}")/ci-busy.sh"

group_running() { # pueue group
    "$POTTS_PUEUE" status --group "$1" --json 2>/dev/null |
        jq -e '[.tasks[] | select(.group == "'"$1"'") | select(.status | if type == "object" then has("Running") else . == "Running" end)] | length > 0' > /dev/null
}

busy_reason() { # [suites]: what this run waits for now, or nothing
    if group_running ab; then echo "an A/B window (pueue group ab)"
    elif ci_busy; then echo "CI (a job here, or a run queued or in progress)"
    elif [ "${1:-}" = suites ] && group_running suites; then
        echo "a suite or gate (pueue group suites)"
    fi
    return 0
}

wait_quiet() { # who [suites]
    local who=$1 suites=${2:-} reason last=""
    while :; do
        reason=$(busy_reason "$suites")
        [ -z "$reason" ] && break
        [ "$reason" != "$last" ] && echo "$who: waiting for $reason to end ($(date +%H:%M))"
        last=$reason
        sleep "${POTTS_WAIT_POLL:-30}"
    done
    [ -n "$last" ] && echo "$who: starting ($(date +%H:%M))"
    return 0
}

gate_lock() { # shared|exclusive who
    local flag=-s what="a gate (GROUP=Gate)"
    [ "$1" = exclusive ] && flag=-x what="the running Kaimon test runs or another gate"
    exec 9>> "${POTTS_GATE_LOCK:-$HOME/potts-queue/gate.lock}"
    flock -n "$flag" 9 && return 0
    echo "$2: waiting for $what to end (gate.lock, $(date +%H:%M))"
    flock "$flag" 9
}

wait_and_lock() { # shared|exclusive who [suites]
    local mode=$1 who=$2 suites=${3:-} reason
    while :; do
        wait_quiet "$who" "$suites"
        gate_lock "$mode" "$who"
        reason=$(busy_reason "$suites")
        [ -z "$reason" ] && return 0
        flock -u 9
        echo "$who: $reason started while waiting for gate.lock; released it ($(date +%H:%M))"
    done
}
