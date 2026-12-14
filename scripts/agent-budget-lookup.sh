#!/usr/bin/env bash
set -uo pipefail
# agent-budget-lookup.sh — Extract token budget from agent frontmatter
# Usage: agent-budget-lookup.sh [--strict] <agent-name>
# Output: integer on stdout.
# Default (legacy contract, tests/hooks/test-agent-budget-lookup.bats): prints 0
#   and exits 0 when the budget is unknown. Kept for existing consumers.
# --strict (audit P2-8): unknown is NOT reported as 0.
#   Exit 0 = budget found (an explicit `token_budget: 0` is a valid 0)
#        3 = unknown: invalid name, no agent file, or no integer budget (stdout empty)
#        4 = read/parse error (stdout empty)
#   Consumers that opt in treat a non-zero exit as "budget not measured".
# Supports both legacy scalar (token_budget: N) and SPEC-156 nested form
# (token_budget: \n  context_window_target: N). Returns context_window_target
# when nested, else the scalar value. The value must be a whole integer.

STRICT=false
if [[ "${1:-}" == "--strict" ]]; then STRICT=true; shift; fi
AGENT_NAME="${1:-}"
BASE_DIR="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

_unknown() {  # $1 message, $2 exit code in strict mode
  if [[ "$STRICT" == true ]]; then echo "agent-budget-lookup: $1" >&2; exit "$2"; fi
  echo "0"; exit 0
}

# Name = one catalogue component: never a path.
if [[ ! "$AGENT_NAME" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ || "$AGENT_NAME" == *..* ]]; then
  _unknown "invalid agent name '${AGENT_NAME}'" 3
fi
AGENT_FILE="$BASE_DIR/.opencode/agents/${AGENT_NAME}.md"
if [[ ! -f "$AGENT_FILE" ]]; then
  _unknown "no agent file for '${AGENT_NAME}'" 3
fi

BUDGET=$(awk '
  /^---$/{ if(++c==2) exit; next }
  c!=1 { next }
  /^token_budget:[[:space:]]*[0-9]+[[:space:]]*(#.*)?$/ { v=$2; sub(/[[:space:]#].*$/,"",v); print v; exit }
  /^token_budget:[[:space:]]*$/ { in_tb=1; next }
  in_tb && /^[[:space:]]+context_window_target:[[:space:]]*[0-9]+[[:space:]]*(#.*)?$/ {
    v=$2; sub(/[[:space:]#].*$/,"",v); print v; exit
  }
  in_tb && /^[^[:space:]]/ { in_tb=0 }
' "$AGENT_FILE" 2>/dev/null) || _unknown "cannot parse ${AGENT_FILE}" 4

if [[ -z "$BUDGET" ]]; then
  _unknown "no integer token_budget for '${AGENT_NAME}'" 3
fi
echo "$BUDGET"
exit 0
