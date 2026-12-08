# Sourced by potts-wait.sh (kaimon-julia.sh, gate.sh). ci_busy succeeds while CI needs
# this PC: a job runs on its runner (Runner.Worker exists), or a run of a workflow with
# self-hosted jobs is queued or in progress on GitHub and one of its self-hosted jobs has
# not completed (or its jobs are not listed yet). The second check covers the gap between
# two jobs of one run, when no Runner.Worker exists for a minute. A run whose self-hosted
# jobs are done does not count: ci.yml's `lock` job waits up to 2 h for CI (CPU) on
# ubuntu-latest after the GPU group, with the PC free. Cloud workflows (CI (CPU), PR CPU
# Tests, PR Fast Checks, Code stats, Dependabot Updates) never use this PC.
# Each workflow is queried on its own, so busy runs of other workflows cannot push a run of
# these out of the list. If gh fails (no network, no auth), it says so on stderr and only
# the Runner.Worker check counts.
CI_REPO=${POTTS_CI_REPO:-PraneethMerugu/Potts.jl}
CI_PC_WORKFLOWS=${POTTS_CI_PC_WORKFLOWS:-"ci.yml docs.yml determinism-nightly.yml compat-1.12.yml check-bounds-weekly.yml cache-warm.yml compathelper.yml main-sync.yml"}
ci_busy() {
    pgrep -x Runner.Worker > /dev/null && return 0
    local wf ids id n
    for wf in $CI_PC_WORKFLOWS; do
        if ! ids=$(gh run list -R "$CI_REPO" --workflow "$wf" --limit 10 \
                --json databaseId,status \
                -q '.[] | select(.status != "completed") | .databaseId' 2>/dev/null); then
            echo "ci-busy: gh run list failed for $wf; checking only for a running CI job" >&2
            return 1
        fi
        for id in $ids; do
            # unfinished self-hosted jobs, or -1 when the run lists no job yet
            n=$(gh api "repos/$CI_REPO/actions/runs/$id/jobs?per_page=100" \
                -q 'if (.jobs | length) == 0 then -1 else
                      [.jobs[] | select(.status != "completed")
                               | select(.labels | index("self-hosted"))] | length end' \
                2>/dev/null) || n=-1
            [ "${n:--1}" -ne 0 ] && return 0
        done
    done
    return 1
}
