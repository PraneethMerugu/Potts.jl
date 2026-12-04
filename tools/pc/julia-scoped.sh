#!/bin/bash
# Julia in its own systemd user scope (D-248): MemoryMax as the coordinator's branch checks
# (40G per process; raised from 24G by the user on 2026-11-29), and a low CPU weight so Lane S yields CPU time to anything else on its
# cores. The caller's CPU affinity (taskset) is inherited. Used as JULIA by item.sh, so
# .github/ci/parallel.sh runs unchanged. POTTS_SLICE puts the scope in a slice whose cap
# covers a group of runs (the gate's lanes and Kaimon test runs use potts-gates.slice, 55G in
# total). Optional: POTTS_SCOPE_PROPS, more scope properties (lane-julia.sh binds a lane to
# its gate's scope), and POTTS_SCOPE_TIMEOUT, seconds after which `timeout -s KILL` inside the
# scope ends the run.
exec systemd-run --user --scope -q ${POTTS_SLICE:+--slice="$POTTS_SLICE"} ${POTTS_SCOPE_PROPS:-} \
    -p MemoryMax=${POTTS_MEMMAX:-40G} -p CPUWeight=${POTTS_CPUWEIGHT:-100} \
    ${POTTS_SCOPE_TIMEOUT:+timeout -s KILL "$POTTS_SCOPE_TIMEOUT"} \
    "${POTTS_JULIA_BIN:-$HOME/.juliaup/bin/julia}" "$@"
