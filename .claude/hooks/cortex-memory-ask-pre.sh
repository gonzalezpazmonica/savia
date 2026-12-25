#!/usr/bin/env bash
# SE-576 S1. PreToolUse de AskUserQuestion. Apagado de fábrica. Salida 2 bloquea.
# Una pregunta de memoria solo sale si es idéntica a un pendiente, hay persona y hay tope.
set -uo pipefail
# Las demás preguntas pasan sin cambios.
# Ref: docs/specs/SE-576-cortex-memoria-de-savia.spec.md
[[ -f "${HOME:-/nonexistent}/.savia/cortex-memory/config.json" ]] || exit 0
command -v python3 >/dev/null 2>&1 || exit 0
exec python3 "$(dirname "${BASH_SOURCE[0]}")/../../scripts/cortex-memory.py" hook ask-pre
