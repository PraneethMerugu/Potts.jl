#!/bin/bash
# The launcher of a gate lane (POTTS_LANE_JULIA, set by kaimon-julia.sh and gate.sh; the test
# runner calls it with Julia's arguments). The lane's Julia runs pinned to its cores
# (POTTS_LANE_CPU), in its own 40G scope in POTTS_SLICE (julia-scoped.sh), under
# `timeout -s KILL $POTTS_LANE_TIMEOUT` inside that scope. The scope is bound to the scope of
# the gate's own Julia (BindsTo=, After=), so a gate that ends, or is cancelled or killed,
# stops its lanes with it.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
parent=$(sed -n 's/^0:://p' /proc/self/cgroup)
unit=${parent##*/}
case $unit in
    *.scope) export POTTS_SCOPE_PROPS="-p BindsTo=$unit -p After=$unit" ;;
    *) unset POTTS_SCOPE_PROPS ;;
esac
if [ -n "${POTTS_LANE_TIMEOUT:-}" ]; then export POTTS_SCOPE_TIMEOUT=$POTTS_LANE_TIMEOUT
else unset POTTS_SCOPE_TIMEOUT; fi
[ -n "${POTTS_LANE_CPU:-}" ] && exec taskset -c "$POTTS_LANE_CPU" "$HERE/julia-scoped.sh" "$@"
exec "$HERE/julia-scoped.sh" "$@"
