#!/bin/bash
# The full gate of a worktree outside Kaimon (GROUP=Gate of test/test_groups.toml): by hand, or
# as a pueue `suites` task. The same run as Kaimon's run_tests(profile = "Gate").
#
#   gate.sh <worktree> [lane regex]
#
# The regex selects lanes by their set, a full match: GPU, Libs, PottsDynamics, PottsModels (three
# shards). Without it, the default lanes run: Libs, PottsDynamics and PottsModels (all but GPU); all of
# them is 'GPU|Libs|PottsDynamics|PottsModels'. The logs go to POTTS_GATE_LOGS (default
# /tmp/gate-<worktree name>): one <lane>.log per lane, precompile.log and summary.txt. The exit
# code is non-zero when a lane failed.
#
# It waits for an A/B window and for CI (potts-wait.sh), and for a pueue `suites` task unless
# it is one; then it takes gate.lock exclusively, so no Kaimon test run starts beside it. It
# never waits while it holds the lock (wait_and_lock). Each lane gets its cores and its own
# 40G scope in potts-gates.slice (lane-julia.sh).
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
[ $# -ge 1 ] || { echo "usage: gate.sh <worktree> [lane regex]" >&2; exit 2; }
WT=$(cd "$1" && pwd)
shift
. "$HERE/potts-wait.sh"
suites=suites
[ "${PUEUE_GROUP:-}" = suites ] && suites=""         # a suites task: not its own lane
wait_and_lock exclusive gate "$suites"
export GROUP=Gate POTTS_SLICE=potts-gates.slice
# HIP reads the hardware queue count when AMDGPU loads (4 by default; D-407)
export GPU_MAX_HW_QUEUES="${GPU_MAX_HW_QUEUES:-8}"
export POTTS_LANE_JULIA="$HERE/lane-julia.sh" POTTS_LANE_CPUS="$POTTS_GATE_CPUS"
export POTTS_GATE_LOGS=${POTTS_GATE_LOGS:-/tmp/gate-$(basename "$WT")}
export POTTS_SCOPE_TIMEOUT=${GATE_TIMEOUT:-14400}
unset HSA_OVERRIDE_GFX_VERSION KAIMON_TEST_RUN_ID KAIMON_TEST_PROFILE POTTS_TEST_NAME POTTS_SCOPE_PROPS
cd "$WT"
exec "$HERE/julia-scoped.sh" --startup-file=no --project=test test/runtests.jl "$@"
