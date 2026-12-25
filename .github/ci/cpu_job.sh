#!/bin/bash
# One CPU test job of pr-tests.yml or ci-cpu.yml (a row of .github/ci/affected.jl), of
# compat-1.12.yml or of check-bounds-weekly.yml, run from the checkout root after the depot
# restore and the precompile.
#
#   OUT=<dir> NAME=<job name> [GROUP_NAME=<group> | CB=<package>] [SHARD=k/n] [WORKERS=n]
#     [THREADS=n] [QA=false] [COV=true] [BOUNDS=yes] [DEPOT_KEY=<key>] bash .github/ci/cpu_job.sh
#
# GROUP_NAME runs `GROUP=<group> test/runtests.jl`; CB runs lib/<CB>/test/runtests.jl under
# --check-bounds=yes, as ci.yml did (CorePotts's control item requires the flag when
# POTTS_CHECK_BOUNDS_LANE is set). BOUNDS=yes runs a GROUP_NAME job under the flag, with
# the same control. COV=true adds --code-coverage for the checkout.
# It writes into OUT: test.log, passlog (POTTS_TEST_PASSLOG), mem_peak_mb (the peak used
# memory of the runner, sampled every 10 s), Manifest.toml, and result.tsv (name, exit
# code, seconds, peak MB, total MB, depot key). It exits with the test's exit code, and
# writes everything also when the test fails.
set -uo pipefail
: "${OUT:?}" "${NAME:?}"
GROUP_NAME=${GROUP_NAME:-} CB=${CB:-} SHARD=${SHARD:-} WORKERS=${WORKERS:-}
THREADS=${THREADS:-} QA=${QA:-} COV=${COV:-} DEPOT_KEY=${DEPOT_KEY:-}
BOUNDS=${BOUNDS:-}
mkdir -p "$OUT"
flags=()
if [ "$COV" = true ]; then flags+=("--code-coverage=@$PWD"); fi
if [ -n "$THREADS" ]; then flags+=("--threads=$THREADS"); fi
if [ -n "$SHARD" ]; then export POTTS_TEST_SHARD="$SHARD"; fi
if [ -n "$WORKERS" ]; then export POTTS_TEST_WORKERS="$WORKERS"; fi
if [ -n "$QA" ]; then export POTTS_TEST_QA="$QA"; fi
export POTTS_TEST_PASSLOG="$OUT/passlog"
if [ -n "$CB" ]; then
    if [ "$CB" = CorePotts ]; then export POTTS_CHECK_BOUNDS_LANE=true; fi
    cmd=(julia --check-bounds=yes "${flags[@]}" --project="lib/$CB/test"
        "lib/$CB/test/runtests.jl")
elif [ -n "$GROUP_NAME" ]; then
    export GROUP="$GROUP_NAME"
    if [ "$BOUNDS" = yes ]; then
        export POTTS_CHECK_BOUNDS_LANE=true
        flags+=(--check-bounds=yes)
    fi
    cmd=(julia "${flags[@]}" --project=test test/runtests.jl)
else
    echo "cpu_job.sh: set GROUP_NAME or CB" >&2
    exit 2
fi
echo "${cmd[*]}"
rm -f "$OUT/.stop"
(
    peak=0
    while [ ! -e "$OUT/.stop" ]; do
        used=$(free -m | awk '/^Mem:/ {print $3}')
        if [ "$used" -gt "$peak" ]; then peak=$used; echo "$peak" > "$OUT/mem_peak_mb"; fi
        sleep 10
    done
) > /dev/null 2>&1 &
start=$(date +%s)
"${cmd[@]}" 2>&1 | tee "$OUT/test.log"
code=${PIPESTATUS[0]}
secs=$(($(date +%s) - start))
touch "$OUT/.stop"
total=$(free -m | awk '/^Mem:/ {print $2}')
peak=$(cat "$OUT/mem_peak_mb" 2> /dev/null || echo 0)
printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$NAME" "$code" "$secs" "$peak" "$total" \
    "${DEPOT_KEY:-none}" > "$OUT/result.tsv"
cp Manifest.toml "$OUT/Manifest.toml"
echo "exit $code after $((secs / 60)) min $((secs % 60)) s; peak memory $peak of $total MB"
exit "$code"
