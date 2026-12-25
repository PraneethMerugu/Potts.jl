#!/bin/bash
# The nightly paired A/B of `main` (D-390), for .github/workflows/nightly-bench.yml only.
#
#   nightly-bench.sh run       time <last benchmarked main>..HEAD of this checkout
#   nightly-bench.sh release   give the pueue lanes back (safe to repeat)
#   nightly-bench.sh issue     file the issue of a `run` that found a regression
#
# It must run as a descendant of the CI job, not as a pueue task. `ab.jl` waits while a CI job
# runs on this PC, except the job that it is itself inside (`ci_job_running`, machine.jl). A
# pueue task is a child of pueued, so it would wait for the job that waits for it. Instead,
# the job holds the lanes: `run` pauses `ab`, `suites` and `heavy-models` and creates
# ~/potts-ci/lane-s.hold, so that ab.sh does not start them again between the CPU and the
# ROCm A/B. A gate or Kaimon test run that starts meanwhile waits for CI (ci-busy.sh).
#
# `run` waits a limited time (NIGHTLY_IDLE_WAIT) for the machine to be idle, and gives up
# after it. A gate that already runs may itself wait for this CI job, so an unlimited wait
# could deadlock.
#
# `run` writes `result`, `failed`, `base` and `head` to $GITHUB_OUTPUT, and its logs to
# $NIGHTLY_OUT. The results:
#   none        nothing that an A/B times changed: the last benchmarked commit advances
#   pass        every A/B passed and graner.jl ran: it advances
#   busy        the machine did not become idle: it stays, so the next night times the range
#   disturbed   ab.jl exit 3: it stays
#   regression  ab.jl exit 1: it stays, and `issue` files an issue
#   unreadable  ab.jl exit 2: the same
#   error       anything else: it stays
# `failed` is true when a step failed, also beside a regression of the other backend.
set -uo pipefail
[ "${GITHUB_ACTIONS:-}" = true ] || { echo "nightly-bench.sh runs only in its CI job" >&2; exit 64; }
CI=${NIGHTLY_CI_DIR:-$HOME/potts-ci}
Q=${NIGHTLY_QUEUE_DIR:-$HOME/potts-queue}
P=${PUEUE:-$HOME/.local/bin/pueue}
LAST=$CI/last-benchmarked-main.txt
HOLD=$CI/lane-s.hold
MARK=$CI/nightly-bench.holding    # the groups that this job paused
OUT=${NIGHTLY_OUT:?}
WORK=$CI/nightly-ab
IDLE_WAIT=${NIGHTLY_IDLE_WAIT:-3600}
AB_TIMEOUT=${NIGHTLY_AB_TIMEOUT:-9000}
LANES="ab suites heavy-models"
mkdir -p "$CI" "$OUT"
# The runner is a system service without a user session: systemctl --user and systemd-run
# --user (ab.sh, julia-scoped.sh, ab.jl) need this to find the user's service manager.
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

hold() {
    local json g
    json=$("$P" status --json) || return 1
    # a hold file that is not this job's is a person's: leave it and the lanes alone
    if [ -e "$HOLD" ]; then echo "lane-s.hold exists already"; return 1; fi
    : > "$MARK" && : > "$HOLD" || return 1
    for g in $LANES; do
        [ "$(jq -r --arg g "$g" '.groups[$g].status // empty' <<< "$json")" = Running ] || continue
        echo "$g" >> "$MARK"
        "$P" pause --group "$g" --wait > /dev/null || return 1    # running tasks go on
    done
}

release() {
    local g
    [ -e "$MARK" ] || return 0
    rm -f "$HOLD"
    while read -r g; do "$P" start --group "$g" > /dev/null || true; done < "$MARK"
    rm -f "$MARK"
    echo "the pueue lanes are released"
}

busy() { # what still runs, or nothing
    local json s n
    json=$("$P" status --json) || { echo "pueue is unreachable"; return; }
    jq -r '.tasks[] | select(.group == "ab" or .group == "suites" or .group == "heavy-models")
        | select(.status | if type == "object" then has("Running") else . == "Running" end)
        | "pueue task \(.id) (\(.group))"' <<< "$json"
    for s in potts-gates.slice potts-models.slice; do
        n=$(systemctl --user show "$s" -p TasksCurrent --value 2> /dev/null)
        [[ $n =~ ^[1-9][0-9]*$ ]] && echo "$s"
    done
    # the scopes that ab.sh waits for, also those of other projects
    n=$(systemctl --user list-units --type=scope --state=running --no-legend --plain \
        2> /dev/null | grep -cE '^run-.*julia')
    [ "$n" = 0 ] || echo "$n scoped Julia runs"
}

checkout() { # name sha: a detached worktree with the lock of the last green CI run
    local dir=$WORK/$1
    git worktree add --quiet --force --detach "$dir" "$2" || return 1
    [ -f "$CI/Manifest.toml" ] && cp "$CI/Manifest.toml" "$dir/Manifest.toml"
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

scoped_julia() { # julia under the 40G scope, or plain when the runner cannot start a scope
    if systemd-run --user --scope -q true 2> /dev/null; then
        "$Q/julia-scoped.sh" "$@"
    else
        echo "no user scope here: Julia runs without the memory cap" >&2
        timeout -s KILL "${POTTS_SCOPE_TIMEOUT:-1800}" julia "$@"
    fi
}

ab() { # backend: prints pass|regression|unreadable|disturbed|error
    local log=$CI/nightly-${head:0:9}-ab-$1.log code verdict
    rm -f "$log"
    timeout --kill-after=60 "$AB_TIMEOUT" \
        "$Q/ab.sh" "nightly-${head:0:9}" "$WORK/base" "$WORK/head" all "$1" >&2
    code=$?
    [ -f "$log" ] && cp "$log" "$OUT/ab-$1.log"
    # Julia also exits 1 on an uncaught error, so 1 and 2 count only with ab.jl's verdict
    verdict=$(grep '^verdict (' "$OUT/ab-$1.log" 2> /dev/null | tail -1)
    case "$code:$verdict" in
        0:*": pass"*) echo pass ;;
        1:*REGRESSION*) echo regression ;;
        2:*UNREADABLE*) echo unreadable ;;
        3:*) echo disturbed ;;
        *) echo "ab.sh $1: exit $code, ${verdict:-no verdict}" >&2; echo error ;;
    esac
}

run() {
    local changed backends reason waited=0 results="" b r failed=false result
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
    if grep -qE '^(src|ext|lib/[^/]+/(src|ext))/' <<< "$changed"; then
        backends="cpu rocm"
    elif grep -qE '^benchmark/|(^|/)Project\.toml$' <<< "$changed"; then
        backends=cpu
    fi
    if [ -z "$backends" ]; then
        note "No package source, benchmark or Project.toml changed: nothing to time."
        advance || finish error true
        finish none false
    fi

    release    # what a killed run left behind
    trap 'release; remove_checkouts' EXIT
    trap 'exit 143' TERM INT HUP
    if ! hold; then
        note "Cannot hold the pueue lanes (pueue does not answer, or a person holds them)."
        finish busy false
    fi
    while reason=$(busy) && [ -n "$reason" ]; do
        if [ "$waited" -ge "$IDLE_WAIT" ]; then
            note "The machine was not idle after $((IDLE_WAIT / 60)) min: $(paste -sd, <<< "$reason")"
            finish busy false
        fi
        sleep 30
        waited=$((waited + 30))
    done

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
    if (cd "$WORK/head" && POTTS_SCOPE_TIMEOUT=1800 scoped_julia -t auto \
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
    local R=$GITHUB_REPOSITORY prefix title body=$OUT/issue.md open same older f prs
    prefix="Nightly A/B: regression ${BASE:0:9}.."
    title="$prefix${HEAD:0:9}"
    prs=$(git log --first-parent --format=%s "$BASE..$HEAD" |
        grep -oE '\(#[0-9]+\)$' | tr -d '()' | paste -sd' ')
    {
        echo "The nightly paired A/B of \`main\` ended **$RESULT** on \`${BASE:0:9}..${HEAD:0:9}\`."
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
    # the list endpoint, not the search: the search index lags
    open=$(gh api --paginate "repos/$R/issues?state=open&per_page=100" \
        --jq '.[] | select(.pull_request == null) | "\(.number)\t\(.title)"') || return 1
    same=$(awk -F'\t' -v t="$title" '$2 == t {print $1; exit}' <<< "$open")
    older=$(awk -F'\t' -v p="$prefix" 'index($2, p) == 1 {print $1; exit}' <<< "$open")
    if [ -n "$same" ]; then
        echo "Issue #$same is open for this range: nothing filed"
    elif [ -n "$older" ]; then
        # the same base with a later head: one issue per unresolved range. Its title takes the
        # new head, so the next night on this head finds it.
        gh issue comment "$older" --repo "$R" --body-file "$body" &&
            gh api -X PATCH "repos/$R/issues/$older" -f title="$title" > /dev/null
    else
        gh issue create --repo "$R" --label bug --title "$title" --body-file "$body"
    fi
}

case "${1:-}" in
    run | release | issue) "$1" ;;
    *) echo "usage: nightly-bench.sh run|release|issue" >&2; exit 64 ;;
esac
