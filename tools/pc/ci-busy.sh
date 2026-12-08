# Sourced by potts-wait.sh (kaimon-julia.sh, gate.sh). ci_busy succeeds while CI needs
# this PC: a job runs on its runner (Runner.Worker exists), or a run of the repo is queued or in
# progress on GitHub. The second check covers the gap between two jobs of one run, when no
# Runner.Worker exists for a minute. Only self-hosted rocm-pc workflows count here (CI is the
# ROCm GPU group since the CPU suites moved to GitHub-hosted runners); cloud workflows
# (CI (CPU), PR CPU Tests, PR Fast Checks, Cache warm, Code stats, CompatHelper, Dependabot
# Updates) never use this PC.
# If gh fails (no network, no auth), it says so on stderr and only the Runner.Worker check counts.
CI_REPO=${POTTS_CI_REPO:-PraneethMerugu/Potts.jl}
ci_busy() {
    pgrep -x Runner.Worker > /dev/null && return 0
    local n
    if n=$(gh run list -R "$CI_REPO" --limit 20 --json status,workflowName \
            -q '[.[] | select(.workflowName == "CI"
                              or .workflowName == "Docs"
                              or .workflowName == "Determinism Nightly"
                              or .workflowName == "Compat (Julia 1.12)"
                              or .workflowName == "Check bounds (Potts, weekly)")
                     | select(.status == "queued" or .status == "in_progress"
                              or .status == "waiting" or .status == "pending")] | length' 2>/dev/null); then
        [ "${n:-0}" -gt 0 ]
    else
        echo "ci-busy: gh run list failed; checking only for a running CI job" >&2
        return 1
    fi
}
