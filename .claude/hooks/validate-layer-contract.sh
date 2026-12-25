#!/usr/bin/env bash
set -uo pipefail
# validate-layer-contract.sh — PreToolUse hook for SE-001 layer contract
# Tier: standard
# Event: PreToolUse on Edit|Write
# Intercepts Core→Enterprise imports BEFORE they land on disk.

LIB_DIR="$(dirname "${BASH_SOURCE[0]}")/lib"
if [[ -f "$LIB_DIR/profile-gate.sh" ]]; then
  # shellcheck source=/dev/null
  source "$LIB_DIR/profile-gate.sh" && profile_gate "standard"
fi

source "$LIB_DIR/analysis-deadline.sh" 2>/dev/null || { echo "BLOCKED: SE-001 falta lib/analysis-deadline.sh; no se puede evaluar." >&2; exit 2; }
savia_deadline "${BASH_SOURCE[0]}" "SE-001"

# savia-env va despues del plazo: savia_deadline relanza el hook y, puesto antes, se ejecutaba dos veces.
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/savia-env.sh"
export CLAUDE_PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$SAVIA_WORKSPACE_DIR}"

# Read hook input from stdin with explicit timeout
savia_read_input 3 "SE-001"
layer_fail() {
  echo "BLOCKED: SE-001 layer contract no pudo validar la edicion: $1" >&2
  echo "Fail-closed: sin ruta legible no se puede comprobar la dependencia Core->Enterprise." >&2
  exit 2
}
[[ -z "$INPUT" ]] && layer_fail "entrada vacia (stdin sin payload)"

# Parse JSON with explicit error handling (no bare except).
# Soporta dos esquemas: Claude Code (tool_input.{file_path,content,new_string})
# y Copilot CLI (toolArgs: cadena JSON con path|file_path y content|new_str|file_text).
parse_field() {
  echo "$INPUT" | python3 -c "
import sys, json
want = sys.argv[1]
try:
    d = json.load(sys.stdin)
    p = d.get('tool_input')
    if not isinstance(p, dict):
        p = {}
    ta = d.get('toolArgs')
    if isinstance(ta, str):
        try:
            ta = json.loads(ta)
        except ValueError:
            ta = {}
    if not isinstance(ta, dict):
        ta = {}
    src = dict(ta); src.update(p)
    if want == 'path':
        v = src.get('file_path', src.get('path', ''))
    else:
        v = src.get('content', src.get('new_string', src.get('new_str', src.get('file_text', ''))))
    v = str(v)
except (ValueError, KeyError, AttributeError, TypeError):
    v = ''
# Texto entero; una pareja suplente suelta se sustituye en vez de abortar la extraccion.
sys.stdout.buffer.write(v.encode('utf-8', 'replace'))
" "$1" 2>/dev/null
}
FILE_PATH=$(parse_field path)
[[ -z "$FILE_PATH" ]] && layer_fail "JSON invalido o sin ruta (tool_input.file_path / toolArgs.path)"

CONTENT=$(parse_field content) || layer_fail "no se puede leer el contenido completo"
[[ -z "$CONTENT" ]] && exit 0

PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$(pwd)}"
cd "$PROJECT_DIR" 2>/dev/null || layer_fail "no se puede entrar en el directorio del proyecto ($PROJECT_DIR)"

# Normalize path relative to project
REL_PATH="${FILE_PATH#$PROJECT_DIR/}"

# Exclusions: validator scripts themselves, the enterprise dir, design docs and tests
case "$REL_PATH" in
  scripts/validate-layer-contract.sh) exit 0 ;;
  .claude/hooks/validate-layer-contract.sh) exit 0 ;;
  .opencode/hooks/validate-layer-contract.sh) exit 0 ;;
  .claude/enterprise/*) exit 0 ;;
  docs/rules/*) ;;
  docs/*) exit 0 ;;
  tests/*) exit 0 ;;
  CHANGELOG.md) exit 0 ;;
esac

# Only guard Core paths
case "$REL_PATH" in
  .opencode/agents/*|.opencode/commands/*|.opencode/skills/*|.claude/rules/*|docs/rules/*|.opencode/hooks/*|CLAUDE.md)
    ;;
  *)
    exit 0
    ;;
esac

# Check for forbidden pattern in the new content
if grep -qE '@\.claude/enterprise/|\.claude/enterprise/' < <(echo "$CONTENT") 2>/dev/null; then
  echo "BLOCKED: SE-001 layer contract violation" >&2
  echo "File: $REL_PATH" >&2
  echo "Core must never reference .claude/enterprise/ (unidirectional dependency)." >&2
  echo "If this file belongs in Enterprise, move it to .claude/enterprise/" >&2
  echo "If this is a legitimate design doc, place it in docs/propuestas/" >&2
  exit 2
fi

exit 0
