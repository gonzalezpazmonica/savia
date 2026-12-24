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
#   - Bash con comandos de mutación (git push/commit/merge, rm, mv, cp,
#     install, apply_patch) — ver WHITELIST_READ_SAFE para excepciones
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
MUTATION_TOOLS="Write|Edit|MultiEdit|apply_patch|create_file|modify_file"

# Comandos de mutación (Bash) — denegados salvo en WHITELIST_READ_SAFE
MUTATION_CMDS='git[[:space:]]+(push|commit|merge|rebase|reset --hard|checkout \.|clean|stash)|^rm[[:space:]]|^mv[[:space:]]|^cp[[:space:]]|install|npm[[:space:]]+i|pip[[:space:]]+install|apt-get[[:space:]]+install|apply_patch|> *[^&|]'

# Whitelist read-safe dentro de Bash (comandos de consulta permitidos)
WHITELIST_READ_SAFE='git[[:space:]]+(status|log|diff|show|fetch|rev-parse|branch|remote|ls-files|check-ignore)|^(ls|cat|grep|rg|find|wc|head|tail|sed -n|awk|jq|python3? -c|bash -n|wc -l)[[:space:]]'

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
  # Línea a línea sobre el comando entero: bloquea la primera que mute y no sea read-safe. Una línea
  # de consulta no exime a las demás.
  OFFENDING=$(printf '%s\n' "$TOOL_INPUT" | grep -aE "$MUTATION_CMDS" | grep -avE "$WHITELIST_READ_SAFE")
  if [[ -n "$OFFENDING" ]]; then
    OFFENDING="${OFFENDING%%$'\n'*}"
    echo "BLOQUEADO [SE-354]: comando de mutación en sesión read-only: ${OFFENDING:0:200}" >&2
    exit 2
  fi

  # El filtro por líneas deja que una consulta exima a la línea entera: cada orden se juzga
  # además por separado. Solo añade bloqueos; cualquier fallo del analizador bloquea.
  JUDGE="$(dirname "${BASH_SOURCE[0]}")/../../scripts/lib/readonly_command_judge.py"
  VERDICT=$(printf '%s' "$TOOL_INPUT" | python3 -I "$JUDGE" 2>/dev/null)
  case $? in
    0) ;;
    3) echo "BLOQUEADO [SE-354]: comando de mutación en sesión read-only: $VERDICT" >&2; exit 2 ;;
    *) echo "BLOQUEADO [SE-354]: en read-only no se puede analizar la orden: ${VERDICT:-el analizador no respondió}. Lanza cada consulta por separado y con texto literal." >&2; exit 2 ;;
  esac
fi

exit 0
