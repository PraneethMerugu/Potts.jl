#!/bin/bash
# The full test gate of a worktree, in parallel (user ruling 2026-11-17: 45G, raised to 55G on 2026-11-18, and about 70% of
# the cores for gates). The lanes are CI's (.github/ci/parallel.sh), one physical-core pair and
# its SMT siblings per process; every Julia process runs in potts-gates.slice (55G in total)
# and keeps its own 40G scope. Cores 12-15/28-31 stay free (benchmarks, RPE, the desktop).
#
#   gate-parallel.sh <worktree> <logdir> [group...]
#
# Groups: PottsModels (3 shards), Potts, Libs (LatticeFields, LatticePDE, CorePotts, MakiePotts,
# Multithreaded, in order), GPU. Default: PottsModels Potts Libs (20 threads); add GPU for the
# device group (24 threads). Writes <logdir>/<lane>.log and .exit ("code seconds") and
# <logdir>/summary.txt; exits non-zero if any lane failed.
#
# Not during an A/B window, and not alongside a CI run (CI uses the same cores).
# At most GATE_LANES (default 5) lanes run at once (user ruling 2026-11-18: 55G, and 5 lanes if
# 55G still OOMs; it did on 2026-11-19). Lanes start longest first; the rest wait for a free slot.
set -u
WT=$(cd "$1" && pwd); LOGS=$2; shift 2
groups=("$@"); [ ${#groups[@]} -eq 0 ] && groups=(PottsModels Potts Libs)
mkdir -p "$LOGS"; rm -f "$LOGS"/*.exit "$LOGS"/summary.txt
cd "$WT"
export POTTS_SLICE=potts-gates.slice
JULIA="$HOME/potts-queue/julia-scoped.sh"
BULK="$HOME/potts-ci/openvt-bulk"
T=${GATE_TIMEOUT:-5400}

# never during an A/B window: wait while a task of the pueue group `ab` is running
ab_running() { "$HOME/.local/bin/pueue" status --group ab --json 2>/dev/null |
    jq -e '[.tasks[] | select(.status | if type == "object" then has("Running") else . == "Running" end)] | length > 0' > /dev/null; }
while ab_running; do echo "waiting for the A/B window to end $(date +%H:%M)"; sleep 60; done
# nor while CI needs this PC: a job running here, or a run queued or in progress on GitHub
# (ci-busy.sh; the GitHub check covers the minute between two jobs of one run)
. "$HOME/potts-queue/ci-busy.sh"
while ci_busy; do echo "waiting for CI to finish $(date +%H:%M)"; sleep 60; done
# nor alongside a Kaimon test run or another gate (both run in potts-gates.slice; kaimon-julia.sh)
slice_busy() { [ "$(systemctl --user show potts-gates.slice -p TasksCurrent --value 2>/dev/null | grep -E "^[0-9]+$" || echo 0)" != 0 ]; }
while slice_busy; do echo "waiting for potts-gates.slice to empty (a Kaimon test run or another gate) $(date +%H:%M)"; sleep 60; done

# precompile once, so the lanes only read the compile cache
for p in test lib/LatticeFields/test lib/LatticePDE/test lib/CorePotts/test lib/MakiePotts/test lib/PottsModels/test; do
    timeout -s KILL 1800 "$JULIA" --project=$p -e 'using Pkg; Pkg.precompile()' >> "$LOGS/precompile.log" 2>&1 ||
        { echo "precompile failed for $p (see $LOGS/precompile.log)"; exit 2; }
done

names=()
MAXL=${GATE_LANES:-5}
launch() { # name cpus command...
    local name=$1 cpus=$2; shift 2
    names+=("$name")
    while [ "$(jobs -rp | wc -l)" -ge "$MAXL" ]; do wait -n; done
    (
        start=$(date +%s)
        taskset -c "$cpus" "$@" > "$LOGS/$name.log" 2>&1
        echo "$? $(( $(date +%s) - start ))" > "$LOGS/$name.exit"
    ) &
}

ordered=()
for g in GPU Libs Potts PottsModels; do
    for h in "${groups[@]}"; do [ "$h" = "$g" ] && ordered+=("$g"); done
done
for h in "${groups[@]}"; do
    case $h in GPU|Libs|Potts|PottsModels) ;; *) ordered+=("$h") ;; esac
done
for g in "${ordered[@]}"; do
    case $g in
        PottsModels)
            for k in 1 2 3; do
                cpus=$(( 2 * (k - 1) ))-$(( 2 * k - 1 )),$(( 2 * (k - 1) + 16 ))-$(( 2 * k + 15 ))
                # POTTS_TEST_SHARD: the one test runner (2026-11-23); POTTSMODELS_SHARD: branches cut before it
                launch "PottsModels-$k-of-3" "$cpus" env OPENVT_PACKAGE_BULK="$BULK" POTTS_TEST_SHARD="$k/3" POTTSMODELS_SHARD="$k/3" GROUP=PottsModels \
                    timeout -s KILL "$T" "$JULIA" -t 4 --project=test test/runtests.jl
            done ;;
        GPU)
            launch GPU 6-7,22-23 env GROUP=GPU POTTS_GPU=rocm timeout -s KILL "$T" "$JULIA" --project=test test/runtests.jl ;;
        Potts)
            launch Potts 8-9,24-25 env GROUP=Potts timeout -s KILL "$T" "$JULIA" --project=test test/runtests.jl ;;
        Libs)
            launch Libs 10-11,26-27 env JULIA="$JULIA" LOGS="$LOGS" T="$T" bash -c '
                for g in LatticeFields LatticePDE CorePotts MakiePotts Multithreaded; do
                    t0=$SECONDS
                    th=1; [ "$g" = Multithreaded ] && th=4
                    GROUP="$g" timeout -s KILL "$T" "$JULIA" -t "$th" --project=test test/runtests.jl
                    rc=$?
                    echo "$rc $(( SECONDS - t0 ))" > "$LOGS/$g.exit"
                    [ "$rc" = 0 ] || exit "$rc"
                done' ;;
        *) echo "unknown group $g"; exit 2 ;;
    esac
done
wait

failed=0
{
    for name in "${names[@]}" LatticeFields LatticePDE CorePotts MakiePotts Multithreaded; do
        [ -f "$LOGS/$name.exit" ] || continue
        read -r code secs < "$LOGS/$name.exit"
        printf '%-22s exit %-3s %3d min %02d s\n' "$name" "$code" $(( secs / 60 )) $(( secs % 60 ))
        [ "$code" = 0 ] || failed=1
    done
} | tee "$LOGS/summary.txt"
grep -q 'exit [1-9]' "$LOGS/summary.txt" && failed=1
exit $failed
