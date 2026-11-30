#!/usr/bin/env bash
# scripts/hook-dispatch-bench.sh — SE-510 S1 (Apéndice A) y D4.
# Banco de latencia por llamada: recuentos (A1), hooks en serie (A2) y en
# paralelo (A3) con pared y CPU de los hijos, y comprobación del presupuesto
# de config/hook-call-budget.json. Evolución de benchmark-hook-dispatch.sh
# (SE-253), que medía spawns vacíos y no los hooks reales.
#
#   bash scripts/hook-dispatch-bench.sh counts
#   bash scripts/hook-dispatch-bench.sh run --tool Bash --rounds 5 [--json]
#   bash scripts/hook-dispatch-bench.sh check --results r.json [--key serial]
#
# Recordatorio de SE-253: Claude Code lanza los hooks de un evento en
# paralelo; la serie mide CPU y procesos, no la espera de la persona.
set -uo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
exec python3 "$here/hook_dispatch_bench.py" "$@"
