#!/bin/bash
set -uo pipefail
# acm-turn-marker.sh — SE-063 Slice 2 PostToolUse hook
#
# Crea marker per-turn cuando el agente lee el INDEX.acm canónico de un proyecto,
# indicando que ha consultado el ACM del proyecto.
#
# Consumidor: .opencode/hooks/acm-enforcement.sh (PreToolUse)
#
# Input: JSON con tool_name=Read + tool_input.file_path via stdin
# Exit: siempre 0 (no-op si no aplica)
#
# Ref: docs/propuestas/SE-063-acm-enforcement-pretool-hook.md

# Profile gate
LIB_DIR="$(dirname "${BASH_SOURCE[0]}")/lib"
if [[ -f "$LIB_DIR/profile-gate.sh" ]]; then
  # shellcheck source=/dev/null
  source "$LIB_DIR/profile-gate.sh" && profile_gate "standard"
fi

if ! command -v jq &>/dev/null; then
  source "$(dirname "${BASH_SOURCE[0]}")/lib/hook-input.sh"; hook_unmeasured_exit acm-turn-marker
fi

INPUT=""
if INPUT=$(timeout 3 cat 2>/dev/null); then
  :
fi
[[ -z "$INPUT" ]] && exit 0

TOOL_NAME=$(printf '%s' "$INPUT" | jq -r '.tool_name // empty' 2>/dev/null)
[[ "$TOOL_NAME" != "Read" ]] && exit 0

FILE_PATH=$(printf '%s' "$INPUT" | jq -r '.tool_input.file_path // empty' 2>/dev/null)
[[ -z "$FILE_PATH" ]] && exit 0

# Solo una lectura del INDEX.acm canónico de un proyecto del workspace, y solo si existe.
# Ruta normalizada respecto al workspace (./, ..) sin resolver enlaces (-s), igual que
# acm-enforcement.sh: un projects/<p> enlazado fuera del workspace sigue siendo un proyecto.
WS_ROOT=$(realpath -m -s -- "${CLAUDE_PROJECT_DIR:-$(pwd)}" 2>/dev/null) || exit 0
if [[ "$FILE_PATH" == /* ]]; then ABS_PATH=$(realpath -m -s -- "$FILE_PATH" 2>/dev/null)
else ABS_PATH=$(realpath -m -s -- "$WS_ROOT/$FILE_PATH" 2>/dev/null); fi
# Estrictamente projects/*/.agent-maps/INDEX.acm con un único nivel de proyecto (sin subdirectorios intermedios)
case "$ABS_PATH" in
  "$WS_ROOT"/projects/*) REL="${ABS_PATH#"$WS_ROOT"/projects/}" ;;
  *) exit 0 ;;
esac
PROJECT_NAME="${REL%%/*}"
[[ -z "$PROJECT_NAME" || "$REL" != "$PROJECT_NAME/.agent-maps/INDEX.acm" ]] && exit 0
[[ -f "$ABS_PATH" ]] || exit 0

source "$(dirname "${BASH_SOURCE[0]}")/lib/acm-turn-id.sh"
TURN_ID=$(acm_turn_id "$INPUT")
[[ -z "$TURN_ID" ]] && exit 0  # sin identidad de turno no se escribe marcador compartido
MARKER_DIR="${TMPDIR:-/tmp}/savia-turn-${TURN_ID}"
mkdir -p "$MARKER_DIR" 2>/dev/null || exit 0

MARKER="$MARKER_DIR/acm-read-${PROJECT_NAME}"
: > "$MARKER" 2>/dev/null || exit 0

exit 0
