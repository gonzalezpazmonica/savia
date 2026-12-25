#!/usr/bin/env bash
# permission-mode-gate.sh — SE-354: Read-Only Permission Mode (policy as code).
# set -uo pipefail
#
# Deniega estructuralmente las tools de mutación cuando la sesión está en modo
# read-only. La denegación es en código, no una promesa al modelo: las tools
# de mutación "no existen" en una sesión read-only.
#
# Modo por sesión: SAVIA_PERMISSION_MODE=read-only|full (default full)
#
# En read-only se bloquean:
#   - Write, Edit, MultiEdit (tools de mutación directas)
#   - Bash, salvo las consultas de scripts/lib/readonly_command_judge.py
#
# exit 0 si el modo no es read-only o la entrada está vacía; exit 2 si se bloquea una
# tool de mutación o si, en read-only, la entrada no se puede leer.
#
# Ref: SE-354 — Read-Only Permission Mode
set -uo pipefail

SAVIA_PERMISSION_MODE="${SAVIA_PERMISSION_MODE:-full}"
[[ "$SAVIA_PERMISSION_MODE" != "read-only" ]] && exit 0

source "$(dirname "${BASH_SOURCE[0]}")/lib/analysis-deadline.sh" 2>/dev/null || { echo "BLOQUEADO [SE-354]: falta lib/analysis-deadline.sh; no se puede evaluar." >&2; exit 2; }
savia_deadline "${BASH_SOURCE[0]}" "SE-354"

# Tools de mutación — denegadas por diseño en read-only
MUTATION_TOOLS="Write|Edit|MultiEdit|NotebookEdit|apply_patch|create_file|modify_file"

# ── Leer entrada PreToolUse (JSON) ────────────────────────────────────────────
savia_read_input 2 "SE-354"
[[ -z "$INPUT" ]] && exit 0

# Sin un objeto con un tool_input objeto (o sin él) no hay nada fiable que mirar: fallo cerrado.
if ! echo "$INPUT" | python3 -c "
import sys, json
d = json.load(sys.stdin)
if not (isinstance(d, dict) and isinstance(d.get('tool_input', {}), dict)):
    sys.exit(1)
" 2>/dev/null; then
  echo "BLOQUEADO [SE-354]: no se pudo leer la entrada del hook; no se puede evaluar en read-only." >&2
  exit 2
fi

TOOL_NAME=$(echo "$INPUT" | python3 -c "
import sys, json
d = json.load(sys.stdin)
print(d.get('tool_name', ''))
" 2>/dev/null) || TOOL_NAME=""
TOOL_INPUT=$(echo "$INPUT" | python3 -c "
import sys, json
d = json.load(sys.stdin)
ti = d.get('tool_input', {}) or {}
v = str(ti.get('command', ti.get('path', ti.get('file_path', ''))))
# Texto entero; una pareja suplente suelta se sustituye en vez de abortar la extraccion.
sys.stdout.buffer.write(v.encode('utf-8', 'replace'))
" 2>/dev/null) || {
  if [[ "$TOOL_NAME" == "Bash" ]]; then
    echo "BLOQUEADO [SE-354]: no se puede leer el comando completo; no se puede evaluar en read-only." >&2
    exit 2
  fi
  TOOL_INPUT=""
}

# ── Verificación 1: tool de mutación directa ──────────────────────────────────
if echo "$TOOL_NAME" | grep -qE "^($MUTATION_TOOLS)$"; then
  echo "BLOQUEADO [SE-354]: '$TOOL_NAME' es una tool de mutación y la sesión está en read-only." >&2
  exit 2
fi

# ── Verificación 2: Bash con comando de mutación ──────────────────────────────
if [[ "$TOOL_NAME" == "Bash" ]]; then
  # Cada orden se juzga por separado contra la lista de consultas; cualquier fallo del
  # analizador bloquea. Salir con 0 no basta: un juez vacío o cortado también sale con 0,
  # así que solo pasa si además escribe exactamente su testigo.
  JUDGE="$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/readonly_command_judge.py"
  VERDICT=$(printf '%s' "$TOOL_INPUT" | python3 -I "$JUDGE" 2>/dev/null)
  case "$?:$VERDICT" in
    0:CONSULTA) ;;
    3:*) echo "BLOQUEADO [SE-354]: comando de mutación en sesión read-only: $VERDICT" >&2; exit 2 ;;
    0:*) echo "BLOQUEADO [SE-354]: en read-only no se puede analizar la orden: el analizador no confirmó la consulta (fichero vacío, cortado o cambiado)." >&2; exit 2 ;;
    *) echo "BLOQUEADO [SE-354]: en read-only no se puede analizar la orden: ${VERDICT:-el analizador no respondió}. Lanza cada consulta por separado y con texto literal." >&2; exit 2 ;;
  esac
fi

exit 0
