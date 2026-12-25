#!/bin/bash
# The nightly paired A/B of `main` (D-390), for .github/workflows/nightly-bench.yml only.
#
#   nightly-bench.sh run       time <last benchmarked main>..HEAD of this checkout
#   nightly-bench.sh issue     file the issue of a regression or an unreadable result, or note
#                              a pass on the open issue of the range
#
# It must run as a descendant of the CI job. `ab.jl` waits while a CI job runs on this PC,
# except the job that it is itself inside (`ci_job_running`, machine.jl).
#
# `run` holds ~/potts-queue/ab.lock exclusively while it times, as ab.sh does, so it waits
# for the scoped Julia runs and new ones wait for it. It gives up after NIGHTLY_IDLE_WAIT
# seconds: an ab.sh that holds the lock may itself wait for this CI job, so an unlimited wait
# could deadlock.
#
# `run` writes `result`, `failed`, `base` and `head` to $GITHUB_OUTPUT, and its logs to
# $NIGHTLY_OUT. The results:
#   none        nothing that an A/B times changed: the last benchmarked commit advances
#   pass        every A/B passed and graner.jl ran: it advances
#   busy        the lock did not become free: it stays, so the next night times the range
#   disturbed   ab.jl exit 3: it stays
#   regression  ab.jl exit 1: it stays, and `issue` files an issue
#   unreadable  ab.jl exit 2: the same
#   error       anything else: it stays
# `failed` is true when a step failed, also beside a regression of the other backend.
set -uo pipefail
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "nightly-bench.sh runs only in its CI job" >&2; exit 64; }
CIDIR=${NIGHTLY_CI_DIR:-$HOME/potts-ci}
LOCK=${POTTS_AB_LOCK:-$HOME/potts-queue/ab.lock}
LAST=$CIDIR/last-benchmarked-main.txt
OUT=${NIGHTLY_OUT:?}
WORK=$CIDIR/nightly-ab
IDLE_WAIT=${NIGHTLY_IDLE_WAIT:-3600}
AB_TIMEOUT=${NIGHTLY_AB_TIMEOUT:-9000}
mkdir -p "$CIDIR" "$OUT" "$(dirname "$LOCK")"
# The runner is a system service without a user session: the systemd-run --user of ab.jl's
# memory cap needs this to find the user's service manager.
export XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-/run/user/$(id -u)}

note() { echo "$*" | tee -a "$OUT/summary.md"; }

finish() { # result failed
    printf 'result=%s\nfailed=%s\nbase=%s\nhead=%s\n' "$1" "$2" "${base:-}" "${head:-}" \
        >> "$GITHUB_OUTPUT"
    note ""
    note "Result: **$1**"
    exit 0
}

advance() { echo "$head" > "$LAST.tmp" && mv "$LAST.tmp" "$LAST" && note "Last benchmarked \`main\`: $head"; }

checkout() { # name sha: a detached worktree with the lock of the last green CI run
    local dir=$WORK/$1
    git worktree add --quiet --force --detach "$dir" "$2" || return 1
    [ -f "$CIDIR/Manifest.toml" ] && cp "$CIDIR/Manifest.toml" "$dir/Manifest.toml"
    (
        cd "$dir" || exit 1
        [ -f .github/ci/lock_rename.sh ] && bash .github/ci/lock_rename.sh Manifest.toml
        taskset -c 0-11,16-27 timeout -s KILL 1800 julia --startup-file=no --project=. \
            -e 'using Pkg; Pkg.resolve(); Pkg.instantiate()'
    ) > "$OUT/instantiate-$1.log" 2>&1
}

remove_checkouts() {
    rm -rf "${WORK:?}"
    git worktree prune
}

ab() { # backend: prints pass|regression|unreadable|disturbed|error
    local log=$OUT/ab-$1.log code verdict
    (cd "$WORK/head" && timeout --kill-after=60 "$AB_TIMEOUT" \
        julia benchmark/ab.jl "$WORK/base" "$WORK/head" all "$1") > "$log" 2>&1
    code=$?
    # Julia also exits 1 on an uncaught error, so 1 and 2 count only with ab.jl's verdict
    verdict=$(grep '^verdict (' "$log" | tail -1)
    case "$code:$verdict" in
        0:*": pass"*) echo pass ;;
        1:*REGRESSION*) echo regression ;;
        2:*UNREADABLE*) echo unreadable ;;
        3:*) echo disturbed ;;
        *) echo "ab.jl $1: exit $code, ${verdict:-no verdict}" >&2; echo error ;;
    esac
}

run() {
    local changed backends results="" b r failed=false result
    head=$(git rev-parse HEAD) || exit 1
    base=$(cat "$LAST" 2> /dev/null) || base=$(git rev-parse HEAD~1)
    note "### Nightly A/B: \`${base:0:9}..${head:0:9}\`"
    note ""
    if ! base=$(git rev-parse --verify --quiet "$base^{commit}") ||
        ! git merge-base --is-ancestor "$base" "$head"; then
        note "The last benchmarked commit is not an ancestor of $head: correct $LAST."
        finish error true
    fi
    if [ "$base" = "$head" ]; then
        note "\`main\` did not move."
        finish none false
    fi
    changed=$(git diff --name-only --no-renames "$base" "$head")
    backends=""
    # a Project.toml can change the device packages (a compat bound of AMDGPU, for example)
    if grep -qE '^(src|ext|lib/[^/]+/(src|ext))/|(^|/)Project\.toml$' <<< "$changed"; then
        backends="cpu rocm"
    elif grep -q '^benchmark/' <<< "$changed"; then
        backends=cpu
    fi
    if [ -z "$backends" ]; then
        note "No package source, benchmark or Project.toml changed: nothing to time."
        advance || finish error true
        finish none false
    fi

    trap remove_checkouts EXIT
    trap 'exit 143' TERM INT HUP
    exec 9>> "$LOCK"
    if ! flock -w "$IDLE_WAIT" 9; then
        note "Scoped Julia runs or another A/B did not end within $((IDLE_WAIT / 60)) min."
        finish busy false
    fi

    remove_checkouts
    if ! checkout base "$base" || ! checkout head "$head"; then
        note "The checkouts could not be prepared (instantiate-*.log)."
        finish error true
    fi
    for b in $backends; do
        r=$(ab "$b")
        note "- $b: $r"
        results="$results $r"
        [ "$r" = error ] && failed=true
    done
    if (cd "$WORK/head" && timeout -s KILL 1800 julia -t auto \
        --project=benchmark benchmark/graner.jl cpu 200 1) > "$OUT/graner.log" 2>&1; then
        note "- graner.jl: \`$(tail -1 "$OUT/graner.log")\`"
    else
        note "- graner.jl: failed (graner.log)"
        failed=true
    fi
    result=pass
    [ "$failed" = true ] && result=error
    for r in disturbed unreadable regression; do    # the last match wins
        case " $results " in *" $r "*) result=$r ;; esac
    done
    if [ "$result" = pass ]; then advance || finish error true; fi
    finish "$result" "$failed"
}

issue() { # needs GH_TOKEN, RESULT, BASE, HEAD and GITHUB_REPOSITORY
    local R=$GITHUB_REPOSITORY range title body=$OUT/issue.md open same older f prs
    range="${BASE:0:9}..${HEAD:0:9}"
    title="Nightly A/B: $RESULT $range"
    # the list endpoint, not the search: the search index lags
    open=$(gh api --paginate "repos/$R/issues?state=open&per_page=100" \
        --jq '.[] | select(.pull_request == null) | "\(.number)\t\(.title)"') || return 1
    same=$(awk -F'\t' -v t="$title" '$2 == t {print $1; exit}' <<< "$open")
    # an open issue of this base, with either result and any head
    older=$(awk -F'\t' -v b="${BASE:0:9}" \
        '$2 ~ "^Nightly A/B: (regression|unreadable) " b "[.][.]" {print $1; exit}' <<< "$open")
    if [ "$RESULT" = pass ]; then
        [ -n "$older" ] || return 0
        {
            echo "The nightly paired A/B passed on \`$range\`, so the last benchmarked commit"
            echo "advanced. Close this issue if nothing is left to attribute. Run:"
            echo "$GITHUB_SERVER_URL/$R/actions/runs/$GITHUB_RUN_ID"
        } > "$body"
        gh issue comment "$older" --repo "$R" --body-file "$body"
        return
    fi
    prs=$(git log --first-parent --format=%s "$BASE..$HEAD" |
        grep -oE '\(#[0-9]+\)$' | tr -d '()' | paste -sd' ')
    {
        echo "The nightly paired A/B of \`main\` ended **$RESULT** on \`$range\`."
        for f in "$OUT"/ab-*.log; do
            grep -qE '^verdict .*(REGRESSION|UNREADABLE)' "$f" || continue
            echo
            echo "**$(basename "$f" .log)**"
            echo '```text'
            grep -E '^case \(|  .*(SLOWER|UNREADABLE)|^(resolution|pass margin|verdict)' "$f"
            echo '```'
        done
        echo
        echo "Pull requests in the range: ${prs:-none}"
        echo
        echo "Commits, newest first:"
        echo '```text'
        git log --first-parent --format='%h %s' "$BASE..$HEAD"
        echo '```'
        echo
        echo "Next (D-390): bisect with targeted A/Bs on these cases, one per merged pull" \
            "request in merge order. The last benchmarked commit did not advance, so the" \
            "next night times the range again. The full logs are artifacts of the run:" \
            "$GITHUB_SERVER_URL/$R/actions/runs/$GITHUB_RUN_ID"
    } > "$body"
    if [ -n "$same" ]; then
        echo "Issue #$same is open for this range: nothing filed"
    elif [ -n "$older" ]; then
        # the same base with a later head or the other result: one issue per unresolved
        # range. Its title takes the new result and head, so the next night finds it.
        gh issue comment "$older" --repo "$R" --body-file "$body" &&
            gh api -X PATCH "repos/$R/issues/$older" -f title="$title" > /dev/null
    else
        gh issue create --repo "$R" --label bug --title "$title" --body-file "$body"
    fi
}

case "${1:-}" in
    run | issue) "$1" ;;
    *) echo "usage: nightly-bench.sh run|issue" >&2; exit 64 ;;
esac
