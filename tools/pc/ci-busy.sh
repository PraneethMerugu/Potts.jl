# Sourced by gate-parallel.sh and kaimon-julia.sh (2026-11-23). ci_busy succeeds while CI needs
# this PC: a job runs on its runner (Runner.Worker exists), or a run of the repo is queued or in
# progress on GitHub. The second check covers the gap between two jobs of one run, when no
# Runner.Worker exists for a minute. Every workflow except CompatHelper runs on this PC.
# If gh fails (no network, no auth), it says so on stderr and only the Runner.Worker check counts.
CI_REPO=${POTTS_CI_REPO:-PraneethMerugu/Potts.jl}
ci_busy() {
    pgrep -x Runner.Worker > /dev/null && return 0
    local n
    if n=$(gh run list -R "$CI_REPO" --limit 20 --json status,workflowName \
            -q '[.[] | select(.workflowName != "CompatHelper")
                     | select(.status == "queued" or .status == "in_progress"
                              or .status == "waiting" or .status == "pending")] | length' 2>/dev/null); then
        [ "${n:-0}" -gt 0 ]
    else
        echo "ci-busy: gh run list failed; checking only for a running CI job" >&2
        return 1
    fi
}
