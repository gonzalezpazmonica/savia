#!/usr/bin/env bash
set -uo pipefail
# kg-pipeline.sh — Extract KG from digest output and persist to SaviaVaults

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXTRACTOR="$SCRIPT_DIR/kg-extract.py"
INPUT="${1:--}"
SOURCE="${2:-unknown}"

if [[ ! -f "$EXTRACTOR" ]]; then
  echo '{"error":"kg-extract.py not found"}' >&2
  exit 2
fi

# Un fallo de lectura no es una entrada vacía: se distingue y se propaga
if ! TEXT=$(cat "$INPUT" 2>/dev/null); then
  echo '{"extracted":false,"error":"input unreadable"}'
  exit 1
fi

if [[ -z "${TEXT//[[:space:]]/}" ]]; then
  echo '{"extracted":false,"reason":"empty input"}' 
  exit 0
fi

if ! OUT=$(printf '%s\n' "$TEXT" | python3 "$EXTRACTOR" --mode deterministic --source "$SOURCE" --quality-gate 2>/dev/null); then
  [[ -n "$OUT" ]] && printf '%s\n' "$OUT"
  echo '{"extracted":false,"error":"extraction failed"}'
  exit 1
fi
printf '%s\n' "$OUT"
# Resultado con clave "error" en el JSON de nivel superior = fallo
python3 -c 'import json,sys; d=json.loads(sys.argv[1]); sys.exit(1 if isinstance(d,dict) and "error" in d else 0)' "$OUT" 2>/dev/null || exit 1
