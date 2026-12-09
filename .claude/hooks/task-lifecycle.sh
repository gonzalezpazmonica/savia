#!/usr/bin/env bash
set -uo pipefail
# task-lifecycle.sh — Log task creation and completion
# Events: TaskCreated, TaskCompleted | Async: true
# SPEC-071: Hook System Overhaul (Slice 4)

# Lectura y descarte sin forks: sin hook_event_name no hay evento que
# registrar (la entrada del banco de latencia es un evento Bash), así que
# se sale antes de savia-env.sh, jq y otel-emit.sh.
INPUT=""
IFS= read -r -d '' -t 3 INPUT || true
[[ -z "$INPUT" ]] && exit 0
[[ "$INPUT" == *'"hook_event_name"'* ]] || exit 0

source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/savia-env.sh"
export CLAUDE_PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$SAVIA_WORKSPACE_DIR}"

EVENT=$(printf '%s' "$INPUT" | jq -r '.hook_event_name // empty' 2>/dev/null) || exit 0
# La guarda de arriba es textual: "hook_event_name" como valor de otro campo
# la pasa. Sin evento real (ausente, vacío o null) no hay nada que registrar.
[[ -z "$EVENT" ]] && exit 0
TASK_ID=$(printf '%s' "$INPUT" | jq -r '.task_id // empty' 2>/dev/null) || exit 0
TASK_SUBJECT=$(printf '%s' "$INPUT" | jq -r '.task_subject // empty' 2>/dev/null) || exit 0
TEAM=$(printf '%s' "$INPUT" | jq -r '.team_name // empty' 2>/dev/null) || true
TEAMMATE=$(printf '%s' "$INPUT" | jq -r '.teammate_name // empty' 2>/dev/null) || true
TIMESTAMP=$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo "unknown")

REPO_ROOT="${CLAUDE_PROJECT_DIR:-$(pwd)}"
LOG_DIR="$REPO_ROOT/output/task-lifecycle"
mkdir -p "$LOG_DIR" 2>/dev/null || true
LOG="$LOG_DIR/lifecycle.jsonl"

ACTION="created"
[[ "$EVENT" == "TaskCompleted" ]] && ACTION="completed"

printf '{"ts":"%s","action":"%s","id":"%s","subject":"%s","team":"%s","teammate":"%s"}\n' \
  "$TIMESTAMP" "$ACTION" "$TASK_ID" "$TASK_SUBJECT" "$TEAM" "$TEAMMATE" >> "$LOG" 2>/dev/null

# SE-313 S1: emitir evento estándar (trazabilidad PBI ↔ agente).
EMIT="$REPO_ROOT/scripts/otel-emit.sh"
if [[ -x "$EMIT" ]]; then
  "$EMIT" "sdd.phase" kind=sdd status=ok phase="$ACTION" task_ref="$TASK_ID" \
    task_subject="$TASK_SUBJECT" retention_days=180 >/dev/null 2>&1 || true
fi
exit 0
