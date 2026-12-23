#!/usr/bin/env bash
set -uo pipefail
# agent-budget-lookup.sh — Extract token budget from agent frontmatter
# Usage: agent-budget-lookup.sh [--strict] <agent-name>
# Output: integer. If agent/budget not found: "0" (contrato historico, lo que
# consumen los hooks desplegados) o, con --strict, "unknown" (presupuesto
# ausente != ilimitado). Exit 0 always.
# Supports both legacy scalar (token_budget: N) and SPEC-156 nested form
# (token_budget: \n  context_window_target: N). Returns context_window_target
# when nested, else the scalar value. The value must be a whole integer
# (1200.5 is not a budget) and the name a catalogue component, never a path.

MISSING="0"
if [[ "${1:-}" == "--strict" ]]; then MISSING="unknown"; shift; fi
AGENT_NAME="${1:-}"
BASE_DIR="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

# El nombre es un componente del catálogo, nunca una ruta (auditoría P2-8).
if [[ ! "$AGENT_NAME" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ || "$AGENT_NAME" == *..* ]]; then
  echo "$MISSING"; exit 0
fi
AGENT_FILE="$BASE_DIR/.opencode/agents/${AGENT_NAME}.md"

if [[ ! -f "$AGENT_FILE" ]]; then
  echo "$MISSING"; exit 0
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
' "$AGENT_FILE" 2>/dev/null)
echo "${BUDGET:-$MISSING}"
exit 0
