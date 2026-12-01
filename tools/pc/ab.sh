#!/bin/bash
# Lane A (D-248): one paired A/B (D-171, D-242) in pueue group `ab` (parallelism 1).
#
#   ab.sh <item> <base-dir> <cand-dir> <cases> <backend>
#
# Drains Lane S (`suites`) and `heavy-models` first: pauses both with --wait (running tasks
# finish cleanly; no new ones start) and waits until none is running. Then waits for
# potts-gates.slice, potts-models.slice, and any transient run-*julia scopes to empty before
# running benchmark/ab.jl from the candidate checkout. Resumes both paused groups when no
# other A/B is queued, unless a hold file exists.
#
# Files: ~/potts-ci/<item>-ab-<backend>.pid, <item>-ab-<backend>.log, a line in <item>-status.
set -u
ITEM=$1 BASE=$2 CAND=$3 CASES=$4 BACKEND=$5
P=${PUEUE:-$HOME/.local/bin/pueue}
CI=$HOME/potts-ci S=$HOME/potts-ci/$ITEM-status
mkdir -p "$CI"
export PATH=$HOME/.juliaup/bin:$PATH
export OPENVT_PACKAGE_BULK=$CI/openvt-bulk
echo $$ > "$CI/$ITEM-ab-$BACKEND.pid"

count() { # count <group> <state>: tasks of that group in that state; exits if pueue fails
    local json n
    json=$("$P" status --json) || { echo "ab-$BACKEND pueue unreachable" >> "$S"; exit 4; }
    n=$(jq --arg g "$1" --arg s "$2" \
        '[.tasks[] | select(.group == $g) | select(.status | if type == "object" then has($s) else . == $s end)] | length' <<< "$json") \
        || { echo "ab-$BACKEND pueue status unreadable" >> "$S"; exit 4; }
    echo "$n"
}

for g in suites heavy-models; do
    if "$P" group 2>/dev/null | grep -qw "$g"; then
        "$P" pause --group "$g" --wait > /dev/null || { echo "ab-$BACKEND cannot pause $g" >> "$S"; exit 4; }
        echo "ab-$BACKEND draining $g $(date +%H:%M)" >> "$S"
        while n=$(count "$g" Running) && [ "$n" != 0 ]; do sleep 30; done
        [ "$n" = 0 ] || exit 4
    fi
done

# Parallel gates and heavy models run inside systemd slices outside pueue's cgroup: wait until empty
slice_tasks() { systemctl --user show "$1" -p TasksCurrent --value 2>/dev/null | grep -E "^[0-9]+$" || echo 0; }
if [ "$(slice_tasks potts-gates.slice)" != 0 ] || [ "$(slice_tasks potts-models.slice)" != 0 ]; then
    echo "ab-$BACKEND waiting for systemd slices $(date +%H:%M)" >> "$S"
fi
scoped() { systemctl --user list-units --type=scope --state=running --no-legend --plain 2>/dev/null | grep -E '^run-.*julia' | wc -l; }
if [ "$(scoped)" != 0 ]; then echo "ab-$BACKEND waiting for scoped Julia runs $(date +%H:%M)" >> "$S"; fi
while [ "$(scoped)" != 0 ] || [ "$(slice_tasks potts-gates.slice)" != 0 ] || [ "$(slice_tasks potts-models.slice)" != 0 ]; do
    sleep 30
done

echo "ab-$BACKEND window start $(date +%H:%M) pid=$$" >> "$S"
# Close the window even if this script is killed (pueue kill sends TERM)
trap 'echo "ab-$BACKEND window end $(date +%H:%M) (aborted)" >> "$S"; exit 143' TERM INT HUP

cd "$CAND" && julia benchmark/ab.jl "$BASE" "$CAND" "$CASES" "$BACKEND" > "$CI/$ITEM-ab-$BACKEND.log" 2>&1
code=$?
echo "ab-$BACKEND $code" >> "$S"
trap - TERM INT HUP
echo "ab-$BACKEND window end $(date +%H:%M)" >> "$S"

# Release paused lanes unless another A/B waits or the coordinator holds them.
if [ "$(count ab Queued)" = 0 ] && [ ! -e "$CI/lane-s.hold" ]; then
    for g in suites heavy-models; do
        "$P" group 2>/dev/null | grep -qw "$g" && "$P" start --group "$g" > /dev/null
    done
fi
exit $code
