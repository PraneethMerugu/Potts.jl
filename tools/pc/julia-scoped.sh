#!/bin/bash
# Julia in its own systemd user scope (D-248): MemoryMax as the coordinator's branch checks
# (40G per process; raised from 24G by the user on 2026-11-29), and a low CPU weight so Lane S yields CPU time to anything else on its
# cores. The caller's CPU affinity (taskset) is inherited. Used as JULIA by item.sh, so
# .github/ci/parallel.sh runs unchanged. POTTS_SLICE puts the scope in a slice whose cap
# covers a group of runs (gate-parallel.sh uses potts-gates.slice, 55G in total).
exec systemd-run --user --scope -q ${POTTS_SLICE:+--slice="$POTTS_SLICE"} -p MemoryMax=${POTTS_MEMMAX:-40G} \
    -p CPUWeight=${POTTS_CPUWEIGHT:-100} "${POTTS_JULIA_BIN:-$HOME/.juliaup/bin/julia}" "$@"
