#!/usr/bin/env bash
# ci-duration.sh — SE-361: mide la duración de la CI (wrapper).
#
# Modos:
#   1. Informe de CI (por defecto): recoge con `gh pr list` + `gh api
#      actions/runs/<id>/jobs` las N últimas PR fusionadas y da, por run, job y
#      paso, la mediana de CI verde, el camino crítico (job más lento) y el
#      reparto preparación/ejecución del job BATS.
#        ci-duration.sh [--last 30] [--repo owner/repo] [--format markdown|json]
#                       [--runs FICHERO.json] [--collect-to FICHERO.json] [--out FICHERO]
#      --runs: lee datos ya recogidos (fixture o caché) sin llamar a gh.
#   2. Presupuesto por job (SE-361 original): `--input jobs.jsonl` con
#      {name, duration_ms, conclusion} → p50/p95 y jobs sobre presupuesto.
#        ci-duration.sh --input jobs.jsonl [--budget 5] [--format markdown|json]
#
# No escribe dentro del repo: la salida va a stdout (o a --out).
# Antes pedía el campo «jobs» a `gh run list`, que no existe; el error se tragaba
# y se medía siempre un caché vacío. Ahora un fallo de gh termina con error.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUDGET=5
FORMAT="markdown"
LAST=30
RUNS=""
INPUT=""
OUT=""
REPO=""
COLLECT_TO=""

while [[ $# -gt 0 ]]; do case "$1" in
  --budget) BUDGET="$2"; shift 2 ;;
  --format) FORMAT="$2"; shift 2 ;;
  --last) LAST="$2"; shift 2 ;;
  --runs) RUNS="$2"; shift 2 ;;
  --input) INPUT="$2"; shift 2 ;;
  --out) OUT="$2"; shift 2 ;;
  --repo) REPO="$2"; shift 2 ;;
  --collect-to) COLLECT_TO="$2"; shift 2 ;;
  --offline|--days) [[ "$1" == "--days" ]] && shift; shift ;;
  *) echo "ci-duration: opción desconocida: $1" >&2; exit 2 ;;
esac; done

run_agg() {
  if [[ "$FORMAT" == "json" ]]; then
    python3 "$ROOT/scripts/ci-duration-agg.py" --input "$INPUT" --budget "$BUDGET" --json
  else
    python3 "$ROOT/scripts/ci-duration-agg.py" --input "$INPUT" --budget "$BUDGET"
  fi
}

run_report() {
  local args=(--last "$LAST" --format "$FORMAT")
  [[ -n "$RUNS" ]] && args+=(--runs "$RUNS")
  [[ -n "$REPO" ]] && args+=(--repo "$REPO")
  [[ -n "$COLLECT_TO" ]] && args+=(--collect-to "$COLLECT_TO")
  python3 "$ROOT/scripts/ci-duration-report.py" "${args[@]}"
}

if [[ -n "$INPUT" ]]; then
  CMD=run_agg
else
  CMD=run_report
fi

if [[ -n "$OUT" ]]; then
  "$CMD" > "$OUT"
  rc=$?
  [[ $rc -eq 0 ]] && echo "Informe ci-duration escrito: $OUT"
  exit $rc
fi
"$CMD"
