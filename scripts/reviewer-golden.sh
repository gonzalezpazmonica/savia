#!/usr/bin/env bash
# SE-560 S2 — mide una revisora contra el golden set (D4). No toca ramas ni PR.
# Uso: reviewer-golden.sh --reviewer {codex|claude} [--model M] [--prompt FICHERO]
#        [--split {tuning|control|all}] [--runs N] [--timeout S] [--dir DIR] [--out DIR]
# Salida: 0 medición completa · 1 conjunto inválido · 2 uso · 3 parcial (inconclusos).
# Gasta cuota de la revisora: casos x runs llamadas, en serie. Ejecutar solo antes de
# cambiar su modelo o su prompt.
set -euo pipefail
exec python3 -I "$(dirname "${BASH_SOURCE[0]}")/reviewer-golden.py" "$@"
