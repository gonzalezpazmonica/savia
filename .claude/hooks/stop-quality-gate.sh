#!/bin/bash
set -uo pipefail
# GIT_* heredadas mandan sobre el cwd: los cambios revisados serían de otro repo.
for _v in $(compgen -e GIT_); do unset "$_v"; done
# stop-quality-gate.sh — Verifica quality gates antes de que Claude termine
# Usado por: settings.json (Stop hook)
# Solo actúa si hay cambios pendientes en el directorio de trabajo
# Profile tier: strict

LIB_DIR="$(dirname "${BASH_SOURCE[0]}")/lib"
if [[ -f "$LIB_DIR/profile-gate.sh" ]]; then
  # shellcheck source=/dev/null
  source "$LIB_DIR/profile-gate.sh" && profile_gate "strict"
fi

INPUT=$(cat)
STOP_ACTIVE=$(echo "$INPUT" | jq -r '.stop_hook_active // false')

# Evitar loop infinito: si ya estamos en un Stop hook, no volver a verificar
if [ "$STOP_ACTIVE" = "true" ]; then
  exit 0
fi

# Verificar si hay cambios en el working tree. Un fallo de git (índice corrupto, etc.) es resultado
# DESCONOCIDO, no árbol limpio; fuera de un repositorio no hay nada que comprobar.
if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  exit 0
fi
GIT_ERR=0
CHANGES=$(git diff --name-only 2>/dev/null) || GIT_ERR=1
STAGED=$(git diff --cached --name-only 2>/dev/null) || GIT_ERR=1
if [ "$GIT_ERR" -eq 1 ]; then
  jq -n '{hookSpecificOutput: {hookEventName: "Stop", additionalContext: "Quality gate: git falló al listar los cambios; el chequeo de secretos es desconocido, no un árbol limpio. Revisa el estado del repositorio."}}'
  exit 0
fi

if [ -z "$CHANGES" ] && [ -z "$STAGED" ]; then
  # No hay cambios, no necesitamos verificar
  exit 0
fi

# Secrets potenciales en los cambios: staged Y sin stage.
SECRET_RE='(password|secret|api[_-]?key|token|private[_-]?key)=["\x27][A-Za-z0-9]'
SECRETS_FOUND=$( { git diff --cached --diff-filter=ACM 2>/dev/null; git diff --diff-filter=ACM 2>/dev/null; } | grep -icE "$SECRET_RE" || true)

if [ "$SECRETS_FOUND" -gt 0 ]; then
  jq -n '{
    decision: "block",
    reason: "Se detectaron posibles secrets en los cambios (staged o sin stage). Revisa antes de continuar."
  }'
  exit 0
fi

exit 0
