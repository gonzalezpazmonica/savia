#!/usr/bin/env bash
set -uo pipefail
# prompt-injection-guard.sh — escanea contenido no fiable en busca de inyección de instrucciones
# SPEC: SE-028 Prompt Injection Guard · P1-3 del mapa de amenazas (bypass por normalización,
#       extensiones, Bash cat y canales sin escanear)
# Profile tier: security (always active)
#
# Envoltorio fino: toda la lógica (normalización NFKC, sin Cf, espacios colapsados, patrones
# en inglés y español, política de rutas, lectura por Bash, salida de WebFetch/MCP/gh/cat)
# vive en scripts/injection-scan.py con los patrones en scripts/lib/injection-patterns.json,
# la misma fuente que usa el port TS. tests/test-prompt-injection-parity.bats compara ambos.
#
# PreToolUse (Read, Bash): rc=2 bloquea la lectura; los avisos sociales van a stderr con rc=0.
# PostToolUse (WebFetch, mcp__*, Bash con gh view/cat/curl): rc=2 devuelve el aviso al modelo
#   (la salida ya existe: Claude Code no deja ocultarla, solo marcarla como no fiable).
# Fail-closed: motor ausente, python3 ausente, timeout o entrada inválida → rc=2.

HOOK_DIR="$(dirname "${BASH_SOURCE[0]}")"
# shellcheck source=/dev/null
source "$HOOK_DIR/../../scripts/savia-env.sh"
export CLAUDE_PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$SAVIA_WORKSPACE_DIR}"

if [[ -f "$HOOK_DIR/lib/profile-gate.sh" ]]; then
  # shellcheck source=/dev/null
  source "$HOOK_DIR/lib/profile-gate.sh" && profile_gate "security"
fi

SCANNER="$HOOK_DIR/../../scripts/injection-scan.py"

_fail_closed() {
  echo "BLOCKED [Prompt Injection Guard]: fail-closed — $1" >&2
  exit 2
}

INPUT=""
if [[ ! -t 0 ]]; then
  if command -v timeout >/dev/null 2>&1 && timeout --version >/dev/null 2>&1; then
    INPUT=$(timeout 3 cat 2>/dev/null)
    READ_RC=$?
  else
    INPUT=$(cat 2>/dev/null)
    READ_RC=$?
  fi
  # Auditoría 2 P2: un timeout (rc=124) o un error de cat dejaba un prefijo truncado que se analizaba
  # como si la lectura hubiese terminado bien. Cualquier rc≠0 es una lectura incompleta → fail-closed.
  [[ $READ_RC -eq 0 ]] || _fail_closed "lectura de stdin incompleta (rc=$READ_RC): timeout o error"
fi
# stdin vacío con tubería/redirección no es «nada que escanear»: es una entrada ilegible → fail-closed.
# Solo una invocación interactiva (tty) sin datos pasa sin escanear.
if [[ -z "$INPUT" ]]; then
  [[ -t 0 ]] && exit 0
  _fail_closed "entrada vacía en stdin (nada que escanear)"
fi

[[ -f "$SCANNER" ]] || _fail_closed "falta el motor de escaneo ($SCANNER)"
command -v python3 >/dev/null 2>&1 || _fail_closed "python3 no está disponible"
command -v jq >/dev/null 2>&1 || _fail_closed "jq no está disponible"

TIMEOUT_CMD=()
command -v timeout >/dev/null 2>&1 && TIMEOUT_CMD=(timeout 8)

VERDICT=$(printf '%s' "$INPUT" | \
  INJECTION_AUDIT_LOG="$CLAUDE_PROJECT_DIR/output/injection-audit.jsonl" \
  INJECTION_WORKSPACE="${SAVIA_WORKSPACE_DIR:-$CLAUDE_PROJECT_DIR}" \
  "${TIMEOUT_CMD[@]}" python3 -I "$SCANNER" hook 2>/dev/null)
RC=$?
[[ $RC -eq 0 ]] || _fail_closed "el motor de escaneo falló (rc=$RC): entrada inválida o timeout"

DECISION=$(printf '%s' "$VERDICT" | jq -r '.decision // empty' 2>/dev/null)
MESSAGE=$(printf '%s' "$VERDICT" | jq -r '.message // empty' 2>/dev/null)
STDOUT=$(printf '%s' "$VERDICT" | jq -r '.stdout // empty' 2>/dev/null)

case "$DECISION" in
  ALLOW) exit 0 ;;
  WARN)
    echo "$MESSAGE" >&2
    [[ -n "$STDOUT" ]] && printf '%s\n' "$STDOUT"
    exit 0 ;;
  BLOCK)
    echo "$MESSAGE" >&2
    exit 2 ;;
  *) _fail_closed "veredicto ilegible del motor de escaneo" ;;
esac
