# Sourced by potts-wait.sh (kaimon-julia.sh, gate.sh). ci_busy succeeds while CI needs
# this PC: a job runs on its runner (Runner.Worker exists), or a run of a workflow with
# self-hosted jobs (CI_PC_WORKFLOWS) is not completed on GitHub and one of its self-hosted
# jobs has not completed (or its jobs are not listed yet). The second check covers the gap
# between two jobs of one run, when no Runner.Worker exists for a minute. A run whose
# self-hosted jobs are done does not count: ci.yml's `lock` job waits up to 2 h for CI (CPU)
# on ubuntu-latest after the GPU group, with the PC free. Cloud workflows (CI (CPU), PR CPU
# Tests, PR Fast Checks, Code stats, Compat (Julia 1.12), Check bounds, CompatHelper,
# Dependabot Updates) never use this PC.
#
# Three REST calls per check, whatever the number of workflows: the runs that are
# `in_progress`, the runs that are `queued` (100 each, so older runs of busy cloud
# workflows cannot push them out), and the newest 50 runs for the `waiting`, `pending` and
# `requested` statuses. Only the runs of CI_PC_WORKFLOWS (by `.path`) then cost one jobs
# call each. potts-wait.sh polls every 30 s: about 360 calls an hour per waiter, under the
# 5,000 an hour of a token. Known gap: a `waiting` or `pending` run of the PC outside the
# newest 50 runs is missed. That is rare: such a run usually waits behind an in-progress
# run of its concurrency group, which the first call counts. If gh fails (no network, no
# auth, rate limit), it says so on stderr and only the Runner.Worker check counts.
CI_REPO=${POTTS_CI_REPO:-PraneethMerugu/PottsDynamics.jl}
CI_PC_WORKFLOWS=${POTTS_CI_PC_WORKFLOWS:-"ci.yml docs.yml determinism-nightly.yml nightly-bench.yml cache-warm.yml main-sync.yml"}
ci_busy() {
    pgrep -x Runner.Worker > /dev/null && return 0
    local wf list q out ids id n err
    err=$(mktemp)
    list=
    for wf in $CI_PC_WORKFLOWS; do list="$list\".github/workflows/$wf\","; done
    list="[${list%,}]"
    ids=
    for q in "status=in_progress&per_page=100" "status=queued&per_page=100" "per_page=50"; do
        if ! out=$(gh api "repos/$CI_REPO/actions/runs?$q" --jq "
                .workflow_runs[] | select(.status != \"completed\")
                | select((.path | split(\"@\")[0]) | IN($list[])) | .id" 2> "$err"); then
            echo "ci-busy: gh api failed ($q: $(head -c 200 "$err")); checking only for a" \
                "running CI job" >&2
            rm -f "$err"
            return 1
        fi
        ids="$ids $out"
    done
    rm -f "$err"
    for id in $(printf '%s\n' $ids | sort -u); do
        [[ $id =~ ^[0-9]+$ ]] || continue
        # unfinished self-hosted jobs, or -1 when the run lists no job yet
        n=$(gh api "repos/$CI_REPO/actions/runs/$id/jobs?per_page=100" --jq '
                if (.jobs | length) == 0 then -1 else
                  [.jobs[] | select(.status != "completed")
                           | select(.labels | index("self-hosted"))] | length end' \
            2>/dev/null) || n=-1
        [ "${n:--1}" -ne 0 ] && return 0
    done
    return 1
}
