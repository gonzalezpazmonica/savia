#!/usr/bin/env bash
set -uo pipefail
# subagent-readonly-guard.sh — Subagentes de solo lectura no escriben (SE-146). PreToolUse.
# Matcher: Edit|Write|MultiEdit|NotebookEdit|Bash
#
# Un subagente cuyas cabeceras `tools:` (.claude/agents/<tipo>.md) declaran solo Read, Glob y Grep no puede
# usar Write, Edit, MultiEdit ni NotebookEdit, ni Bash salvo órdenes de lectura conocidas. Un agente con
# `read_only_except:` puede escribir solo en esas rutas (su informe, CRIT-035). Sesión principal (sin
# `agent_id` ni `agent_type` en el payload): no decide nada. Un subagente cuyo tipo no se puede determinar
# falla cerrado. Núcleo y reglas: lib/subagent_ro_guard.py y docs/rules/domain/subagent-readonly-guard.md.
#
# OpenCode: el puente de savia-gates ejecuta este hook desde settings.json, pero el motor no entrega la
# identidad del subagente en tool.execute.before, así que allí la llamada cuenta como sesión principal.
# Adaptado de subagent-read-only-guard.py de davila7/claude-code-templates (MIT).

LIB_DIR="$(dirname "${BASH_SOURCE[0]}")/lib"
if [[ -f "$LIB_DIR/profile-gate.sh" ]]; then
  # shellcheck source=/dev/null
  source "$LIB_DIR/profile-gate.sh" && profile_gate "security"
fi

ROOT="${CLAUDE_PROJECT_DIR:-${SAVIA_WORKSPACE_DIR:-$(pwd)}}"

deny() {
  local reason="$1"
  reason="${reason//\\/\\\\}"; reason="${reason//\"/\\\"}"
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' "$reason"
  exit 0
}

INPUT=$(timeout 5 cat 2>/dev/null) || INPUT=""
[[ -z "$INPUT" ]] && exit 0

# Camino rápido: las claves de agente las pone el motor en el nivel superior del payload; sin ellas es la
# sesión principal. Solo «no aparece» (grep 1) deja pasar; un error de grep (2 o más) va al núcleo.
printf '%s' "$INPUT" | grep -qaE '"agent_(id|type)"'; rc=$?
[[ $rc -eq 1 ]] && exit 0

# Con campos de agente, sin núcleo no se sabe qué subagente es: falla cerrado.
command -v python3 >/dev/null 2>&1 || deny "Guard de subagentes de solo lectura: python3 no disponible; no se puede comprobar el tipo del subagente (SE-146)"
if ! OUT=$(printf '%s' "$INPUT" | timeout 10 python3 "$LIB_DIR/subagent_ro_guard.py" --root "$ROOT" 2>/dev/null); then
  deny "Guard de subagentes de solo lectura: el guard falló; no se puede comprobar el tipo del subagente (SE-146)"
fi
[[ -n "$OUT" ]] && printf '%s\n' "$OUT"
exit 0
