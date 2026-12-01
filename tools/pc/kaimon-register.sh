#!/bin/bash
# Allow (or remove) a worktree's Julia projects in Kaimon (user approval 2026-11-23).
#
#   kaimon-register.sh add <worktree>      allow the worktree's packages and test projects
#   kaimon-register.sh remove <worktree>   drop every entry under <worktree>
#   kaimon-register.sh list                show the allowed projects
#
# "add" makes one entry for every directory with a Project.toml among <worktree>,
# <worktree>/test, <worktree>/lib/*/ and <worktree>/lib/*/test. Kaimon needs both kinds:
# start_session takes a test project (a REPL in that environment), and run_tests looks up the
# launch settings of the package root. Every entry starts Julia through kaimon-julia.sh (40G
# scope; test runs wait for A/B windows, CI jobs and gates). Run "remove" before deleting a
# worktree. The file is rewritten atomically; a running Kaimon reads it on the next call.
set -eu
CONF="${XDG_CONFIG_HOME:-$HOME/.config}/kaimon/projects.json"
WRAP="$HOME/potts-queue/kaimon-julia.sh"
cmd=${1:-}; [ -f "$CONF" ] || echo '{"projects": []}' > "$CONF"

write() { # jq filter, args...
    local tmp="$CONF.tmp.$$"
    jq "$@" "$CONF" > "$tmp" && [ -s "$tmp" ] && mv "$tmp" "$CONF" ||
        { rm -f "$tmp"; echo "kaimon-register: update failed; $CONF unchanged" >&2; exit 1; }
}

case $cmd in
    add)
        WT=$(cd "$2" && pwd)
        dirs=()
        for d in "$WT" "$WT/test" "$WT"/lib/*/ "$WT"/lib/*/test; do
            d=${d%/}; [ -f "$d/Project.toml" ] && dirs+=("$d")
        done
        [ ${#dirs[@]} -gt 0 ] || { echo "no Project.toml under $WT" >&2; exit 1; }
        list=$(printf '%s\n' "${dirs[@]}")
        write --arg dirs "$list" --arg wrap "$WRAP" '
            ($dirs | split("\n") | map(select(. != ""))) as $ds
            | .projects = ([.projects[] | select(.project_path as $p | $ds | index($p) | not)]
                + [$ds[] | {project_path: ., enabled: true, launch_config: {
                    julia_bin: $wrap, threads: "4", heap_size_hint: "16G",
                    startup_file: false, instantiate: "never"}}])'
        echo "allowed ${#dirs[@]} projects under $WT" ;;
    remove)
        WT=${2%/}; [ -d "$WT" ] && WT=$(cd "$WT" && pwd)
        n=$(jq --arg wt "$WT" '[.projects[] | select(.project_path == $wt or (.project_path | startswith($wt + "/")))] | length' "$CONF")
        write --arg wt "$WT" '.projects |= map(select(.project_path != $wt and (.project_path | startswith($wt + "/") | not)))'
        echo "removed $n projects under $WT" ;;
    list)
        jq -r '.projects[] | "\(if .enabled then "on " else "off" end) \(.project_path)"' "$CONF" ;;
    *)
        sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
