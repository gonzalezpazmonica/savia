#!/usr/bin/env bash
# SE-576 S1. PreToolUse de AskUserQuestion: una pregunta de memoria solo se muestra si es
# idéntica a un pendiente, hay una persona delante y no se ha preguntado hoy. Salida 2 bloquea.
# Las demás preguntas pasan sin cambios. Apagado de fábrica.
# Ref: docs/specs/SE-576-cortex-memoria-de-savia.spec.md
set -uo pipefail
[[ -f "${HOME:-/nonexistent}/.savia/cortex-memory/config.json" ]] || exit 0
command -v python3 >/dev/null 2>&1 || exit 0
exec python3 "$(dirname "${BASH_SOURCE[0]}")/../../scripts/cortex-memory.py" hook ask-pre
