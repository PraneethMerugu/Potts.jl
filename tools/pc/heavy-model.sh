#!/bin/bash
# Heavy model lane runner (pueue group `heavy-models`):
#
#   heavy-model.sh <workdir> <secs> <log|-> <cmd...>
#
# Runs <cmd...> inside <workdir> under potts-models.slice (40G, CPUWeight=25) via
# julia-scoped.sh and timeout -s KILL <secs>, after waiting for any A/B window or CI run
# to finish. Staggers concurrent starts by 10 s to avoid precompile/depot contention.
set -u
if [ $# -lt 4 ]; then
    echo "usage: heavy-model.sh <workdir> <secs> <log|-> <cmd...>" >&2
    exit 64
fi
WORKDIR=$(cd "$1" && pwd); SECS=$2 LOG=$3; shift 3
HERE=$(cd "$(dirname "$0")" && pwd)
P=${PUEUE:-$HOME/.local/bin/pueue}
CI=$HOME/potts-ci
mkdir -p "$CI"

export PATH=$HOME/.juliaup/bin:$PATH
export JULIA_PKG_GC_AUTO=false
export JULIA_MAX_NUM_PRECOMPILE_FILES=50
export POTTS_SLICE=potts-models.slice
export POTTS_CPUWEIGHT=${POTTS_CPUWEIGHT:-25}
export POTTS_MEMMAX=${POTTS_MEMMAX:-40G}
export POTTS_JULIA_BIN=${POTTS_JULIA_BIN:-$HOME/.juliaup/bin/julia}
export OPENVT_PACKAGE_BULK=${OPENVT_PACKAGE_BULK:-$CI/openvt-bulk}

. "$HERE/ci-busy.sh"
ab_running() {
    "$P" status --group ab --json 2>/dev/null |
        jq -e '[.tasks[] | select(.group == "ab") | select(.status | if type == "object" then has("Running") else . == "Running" end)] | length > 0' > /dev/null
}
while ab_running || ci_busy; do
    echo "heavy-model: waiting for A/B or CI to finish ($(date +%H:%M))" >&2
    sleep 30
done

# Provide a clean julia shim outside the git worktree so scoped 40G limits apply to `julia ...`.
SHIM_DIR=$CI/.heavy-bin
mkdir -p "$SHIM_DIR"
ln -sf "$HERE/julia-scoped.sh" "$SHIM_DIR/julia"
export PATH="$SHIM_DIR:$PATH"
unset HSA_OVERRIDE_GFX_VERSION

flock "$CI/.heavy-start.lock" sleep 10
cd "$WORKDIR" || exit 1
if [ "$LOG" = "-" ]; then
    exec timeout -s KILL "$SECS" taskset -c 0-11,16-27 bash -c "$*"
else
    mkdir -p "$(dirname "$LOG")"
    exec timeout -s KILL "$SECS" taskset -c 0-11,16-27 bash -c "$*" > "$LOG" 2>&1
fi
