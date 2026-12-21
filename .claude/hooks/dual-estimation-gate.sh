#!/usr/bin/env bash
set -uo pipefail

# dual-estimation-gate.sh — SPEC-078 Phase 1
# PostToolUse hook: warns if spec/PBI has effort estimation
# but is missing dual scale (agent + human).
# Tier: standard | Exit: always 0 (warning only, never blocks)

LIB_DIR="$(dirname "${BASH_SOURCE[0]}")/lib"
if [[ -f "$LIB_DIR/profile-gate.sh" ]]; then
  # shellcheck source=/dev/null
  source "$LIB_DIR/profile-gate.sh"
  profile_gate "standard"
fi

# Read tool input from stdin
input=$(cat)

# Claude Code: tool_input.file_path. Copilot CLI: toolArgs (cadena JSON) con path|file_path.
file_path=$(echo "$input" | python3 -c "
import sys, json
try:
    d = json.load(sys.stdin)
    p = d.get('tool_input')
    ta = d.get('toolArgs')
    if isinstance(ta, str):
        ta = json.loads(ta)
    for src in (p, ta):
        if isinstance(src, dict) and (src.get('file_path') or src.get('path')):
            print(src.get('file_path') or src.get('path')); break
except (ValueError, AttributeError, TypeError):
    sys.exit(3)
" 2>/dev/null)
parse_rc=$?
if [[ $parse_rc -ne 0 ]]; then
  echo "Dual Estimation: entrada ilegible (rc=$parse_rc); no se comprueba la estimacion. (Warning - no bloquea)" >&2
  exit 0
fi
if [[ -z "$file_path" ]]; then
  echo "Dual Estimation: sin file_path en la entrada; no se comprueba la estimacion. (Warning - no bloquea)" >&2
  exit 0
fi

# Filter: only spec/PBI/task files
case "$file_path" in
  *.spec.md|*/backlog/pbi/*.md|*/backlog/task/*.md) ;;
  *) exit 0 ;;
esac

if [[ ! -f "$file_path" ]]; then
  echo "Dual Estimation: $file_path no existe; no se comprueba la estimacion. (Warning - no bloquea)" >&2
  exit 0
fi

content=$(cat "$file_path" 2>/dev/null || true)
if [[ -z "$content" ]]; then
  echo "Dual Estimation: $file_path vacio o ilegible; no se comprueba la estimacion. (Warning - no bloquea)" >&2
  exit 0
fi

# Check if file has ANY estimation
if ! echo "$content" | grep -qiE "(effort|esfuerzo|estimat|hours|horas|minutes|minutos)"; then
  exit 0  # No estimation yet — draft stage, don't interrupt
fi

# Check for agent scale
has_agent=false
echo "$content" | grep -qiE "(agent.*(effort|min)|agent_effort|agente.*(esfuerzo|min))" && has_agent=true

# Check for human scale
has_human=false
echo "$content" | grep -qiE "(human.*(effort|hour|hora)|human_effort|humano.*(esfuerzo|hora))" && has_human=true

if [[ "$has_agent" == "true" && "$has_human" == "true" ]]; then
  exit 0  # Both scales present
fi

# Build warning
filename=$(basename "$file_path")
missing=""
[[ "$has_agent" == "false" ]] && missing="agent (agent_effort_minutes)"
[[ "$has_human" == "false" ]] && { [[ -n "$missing" ]] && missing="$missing + "; missing="${missing}human (human_effort_hours)"; }

echo "Dual Estimation: $filename tiene estimación pero falta escala $missing." >&2
echo "" >&2
echo "  Toda spec/PBI con estimación necesita las dos escalas:" >&2
echo "    agent_effort_minutes:  XX   (tiempo real del agente)" >&2
echo "    human_effort_hours:    XX   (tiempo equivalente humano)" >&2
echo "    review_effort_minutes: XX   (revisión humana del output)" >&2

exit 0
