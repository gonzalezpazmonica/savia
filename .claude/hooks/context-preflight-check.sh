#!/usr/bin/env bash
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/savia-env.sh"
export CLAUDE_PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$SAVIA_WORKSPACE_DIR}"
# ─────────────────────────────────────────────────────────────────────────────
# PreToolUse Hook: context-preflight-check.sh (SPEC-157)
#
# Multi-source token preflight for Task tool dispatches.
# Calls scripts/context-preflight-check.sh (estimator) and:
#   - Emits warn to stderr when projected > 80% of agent budget
#   - Emits skill suggestions: context-rot-strategy, context-task-classifier
#   - Blocks (exit 2) when SAVIA_BUDGET_ENFORCEMENT=block + policy=block + exceeded
#
# Env:
#   SAVIA_PREFLIGHT           = on (default) | off
#   SAVIA_BUDGET_ENFORCEMENT  = warn (default) | block | off
#
# This hook runs AFTER spec156-token-budget-projection.sh in the PreToolUse
# Task chain. It adds multi-source estimation (file refs, skill refs, caching)
# on top of SPEC-156's basic projection.
#
# SPEC-157 Slice 2.
# ─────────────────────────────────────────────────────────────────────────────

PREFLIGHT="${SAVIA_PREFLIGHT:-on}"
[ "$PREFLIGHT" = "off" ] && exit 0

ENFORCE="${SAVIA_BUDGET_ENFORCEMENT:-warn}"

# Fail-closed: con ENFORCE=block un estimador ausente o roto, una salida no
# JSON, un verdict ausente/desconocido o la falta de jq no pueden pasar como
# "ok"; con warn se avisa y se deja pasar.
_estimator_failed() {
  echo "SPEC-157 preflight: no se pudo estimar el contexto de ${AGENT:-?} ($1)" >&2
  if [ "$ENFORCE" = "block" ]; then
    echo "BLOCKED: preflight sin presupuesto verificable para ${AGENT:-?}." >&2
    exit 2
  fi
  exit 0
}

INPUT=$(cat)
# Sin jq no se puede leer ni la herramienta: con ENFORCE=block no se deja pasar.
command -v jq >/dev/null 2>&1 || _estimator_failed "jq no disponible"
TOOL_NAME=$(printf '%s' "$INPUT" | jq -r '.tool_name // empty' 2>/dev/null || true)
[ "$TOOL_NAME" = "Task" ] || [ "$TOOL_NAME" = "Agent" ] || exit 0

AGENT=$(printf '%s' "$INPUT" | jq -r '.tool_input.subagent_type // empty' 2>/dev/null || true)
PROMPT=$(printf '%s' "$INPUT" | jq -r '.tool_input.prompt // empty' 2>/dev/null || true)
[ -z "$AGENT" ] && exit 0

PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$(pwd)}"
# Locate estimator relative to this hook's own location (robust to PROJECT_DIR changes)
_HOOK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ESTIMATOR="$_HOOK_DIR/../../scripts/context-preflight-check.sh"
# Fallback: also check PROJECT_DIR/scripts/
[ -f "$ESTIMATOR" ] || ESTIMATOR="$PROJECT_DIR/scripts/context-preflight-check.sh"

# Estimador ausente: fail-closed con ENFORCE=block, aviso con warn
[ -f "$ESTIMATOR" ] || _estimator_failed "estimador no encontrado"

export PROJECT_DIR

RESULT=$(printf '%s' "$PROMPT" | bash "$ESTIMATOR" "$AGENT" 2>/dev/null) || _estimator_failed "estimador con error"
command -v jq >/dev/null 2>&1 || _estimator_failed "jq no disponible"
printf '%s' "$RESULT" | jq -e 'type == "object"' >/dev/null 2>&1 \
  || _estimator_failed "salida del estimador no es JSON"
ERR=$(printf '%s' "$RESULT" | jq -r '.error // empty' 2>/dev/null) \
  || _estimator_failed "no se pudo leer .error"
[ -n "$ERR" ] && _estimator_failed "$ERR"

VERDICT=$(printf '%s' "$RESULT" | jq -r '.verdict // empty' 2>/dev/null) \
  || _estimator_failed "no se pudo leer .verdict"
case "$VERDICT" in
  ok) exit 0 ;;
  warn|exceeded) ;;
  *) _estimator_failed "verdict ausente o desconocido" ;;
esac

PROJECTED=$(printf '%s' "$RESULT" | jq -r '.projected // 0' 2>/dev/null || echo 0)
BUDGET=$(printf '%s' "$RESULT"   | jq -r '.budget // 0'    2>/dev/null || echo 0)
POLICY=$(printf '%s' "$RESULT"   | jq -r '.policy // "warn"' 2>/dev/null || echo "warn")

# Emit warning + suggestions
{
  echo ""
  echo "═══ SPEC-157 Context Pre-Flight Check ═══"
  echo "Agent : $AGENT"
  echo "Load  : $PROJECTED / $BUDGET tokens ($VERDICT)"
  echo "Action: compact context before dispatching this task"
  echo "Skills: context-rot-strategy · context-task-classifier"
  echo "═════════════════════════════════════════"
} >&2

# Block only on explicit enforcement + exceeded + agent policy=block
if [ "$ENFORCE" = "block" ] && [ "$VERDICT" = "exceeded" ] && [ "$POLICY" = "block" ]; then
  echo "BLOCKED: context budget exceeded for $AGENT. Split the task or compact context first." >&2
  exit 2
fi

exit 0
