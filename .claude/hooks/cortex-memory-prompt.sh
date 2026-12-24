#!/usr/bin/env bash
# SE-576 S1. UserPromptSubmit: «¿qué recuerdas?», «recuerda que…», «apaga la memoria», cómo proponer.
# Apagado de fábrica: sin ~/.savia/cortex-memory/config.json no hace nada.
# Ref: docs/specs/SE-576-cortex-memoria-de-savia.spec.md
set -uo pipefail
[[ -f "${HOME:-/nonexistent}/.savia/cortex-memory/config.json" ]] || exit 0
command -v python3 >/dev/null 2>&1 || exit 0
exec python3 "$(dirname "${BASH_SOURCE[0]}")/../../scripts/cortex-memory.py" hook prompt
