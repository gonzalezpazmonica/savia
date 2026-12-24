#!/usr/bin/env bash
# SE-576 S1. Stop: si hay recuerdos pendientes y hoy no se ha preguntado, lo recuerda una vez.
# Apagado de fábrica.
# Ref: docs/specs/SE-576-cortex-memoria-de-savia.spec.md
set -uo pipefail
[[ -f "${HOME:-/nonexistent}/.savia/cortex-memory/config.json" ]] || exit 0
command -v python3 >/dev/null 2>&1 || exit 0
exec python3 "$(dirname "${BASH_SOURCE[0]}")/../../scripts/cortex-memory.py" hook stop
