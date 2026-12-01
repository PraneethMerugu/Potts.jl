#!/bin/bash
# Read-only status summary of pueue lanes, systemd slices, and CI activity (zero Julia RAM).
set -u
P=${PUEUE:-$HOME/.local/bin/pueue}
. "$HOME/potts-queue/ci-busy.sh"

echo "=== Slices ==="
for s in potts-gates.slice potts-models.slice; do
    tasks=$(systemctl --user show "$s" -p TasksCurrent --value 2>/dev/null || echo "n/a")
    mem=$(systemctl --user show "$s" -p MemoryCurrent --value 2>/dev/null || echo "n/a")
    echo "  $s: TasksCurrent=$tasks MemoryCurrent=$mem"
done

echo "=== CI ==="
if ci_busy 2>/dev/null; then
    echo "  ci_busy=true"
else
    echo "  ci_busy=false"
fi

echo "=== Pueue Groups ==="
"$P" group 2>/dev/null || echo "  pueue unreachable"

echo "=== Active / Queued Pueue Tasks ==="
"$P" status --json 2>/dev/null | jq -r '
    .tasks | to_entries[]
    | select(.value.status | if type == "object" then (has("Done") | not) else (. != "Done") end)
    | "  #\(.key) [\(.value.group)] \(.value.status | if type == "object" then keys[0] else . end) \(.value.label // "") :: \(.value.command)"
' 2>/dev/null || true
