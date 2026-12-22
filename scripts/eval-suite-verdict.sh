#!/usr/bin/env bash
# eval-suite-verdict.sh — veredicto de la suite mock de eval-workspace.sh.
# Uso: <salida de la suite> | bash scripts/eval-suite-verdict.sh <exit-real>
# PASS solo si el exit real es 0 y aparecen los contadores Passed y Failed con
# Failed == 0. Sin contadores o con Failed > 0 es FAIL (auditoría 2026-12-11).
set -uo pipefail
# shellcheck source=lib/uint.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/uint.sh" || { echo "FAIL: sin lib/uint.sh"; exit 1; }

RC="${1:-}"
(require_uint exit "$RC" 255) || { echo "FAIL: exit real de la suite no indicado" ; exit 1; }

OUT=$(sed $'s/\x1b\\[[0-9;]*m//g')
PASSED=$(grep -oE '^[[:space:]]*Passed:[[:space:]]*[0-9]+' <<<"$OUT" | tail -1 | grep -oE '[0-9]+$')
FAILED=$(grep -oE '^[[:space:]]*Failed:[[:space:]]*[0-9]+' <<<"$OUT" | tail -1 | grep -oE '[0-9]+$')

if [[ -z "$PASSED" || -z "$FAILED" ]]; then
  echo "FAIL: la suite no imprimió los contadores Passed/Failed (exit $RC)"; exit 1
fi
(require_uint Failed "$FAILED") || { echo "FAIL: contador Failed ilegible (exit $RC)"; exit 1; }
if [[ "$RC" -ne 0 || "$FAILED" -ne 0 ]]; then
  echo "FAIL: $PASSED passed, $FAILED failed (exit $RC)"; exit 1
fi
echo "PASS: $PASSED passed, $FAILED failed"
