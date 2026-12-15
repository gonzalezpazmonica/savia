#!/usr/bin/env bash
# scripts/relacion-capture.sh — SE-255 Slice 3
# Captura automatica de entradas en el libro de la relacion.
# Tipos: override, error_reconocido, acierto_verificado, no_se_declarado,
#        enmienda_criterio, feedback_explicito.
#
# Uso: bash scripts/relacion-capture.sh <tipo> <texto> [--claim-id ID] [--contexto FILE]
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(dirname "$SCRIPT_DIR")"
LEDGER="${LEDGER:-$ROOT/data/relacion/ledger.jsonl}"
TIPO="${1:-}"
TEXTO="${2:-}"
CLAIM_ID=""
CONTEXTO=""

shift 2 2>/dev/null || true
while [[ $# -gt 0 ]]; do
  case "$1" in
    --claim-id) CLAIM_ID="$2"; shift 2 ;;
    --contexto) CONTEXTO="$2"; shift 2 ;;
    *) shift ;;
  esac
done

if [[ -z "$TIPO" || -z "$TEXTO" ]]; then
  echo "Usage: $0 <tipo> <texto> [--claim-id ID] [--contexto FILE]"
  echo "Tipos: override, error_reconocido, acierto_verificado, no_se_declarado, enmienda_criterio, feedback_explicito"
  exit 2
fi

# Validar tipo
VALID_TYPES="override error_reconocido acierto_verificado no_se_declarado enmienda_criterio feedback_explicito"
if ! echo "$VALID_TYPES" | grep -qw "$TIPO"; then
  echo "ERROR: tipo invalido '$TIPO'. Validos: $VALID_TYPES" >&2
  exit 1
fi

mkdir -p "$(dirname "$LEDGER")"

# Leer hash anterior para encadenamiento
PREV_HASH="null"
if [[ -f "$LEDGER" ]]; then
  LAST_LINE=$(tail -1 "$LEDGER" 2>/dev/null || echo "")
  if [[ -n "$LAST_LINE" ]]; then
    PREV_HASH=$(echo "$LAST_LINE" | sha256sum | awk '{print $1}')
  fi
fi

# Generar entry_id unico
ENTRY_ID="${TIPO}-$(date +%Y%m%d-%H%M%S)-$$"

# Construir entrada JSON. Los campos viajan por entorno/argumentos, nunca
# interpolados en el código Python (el texto es entrada no confiable).
TS="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
ENTRY_ID="$ENTRY_ID" TIPO="$TIPO" TEXTO="$TEXTO" TS="$TS" PREV_HASH="$PREV_HASH" \
CLAIM_ID="$CLAIM_ID" CONTEXTO="$CONTEXTO" python3 -c '
import json, os
e = os.environ
entry = {
    "entry_id": e["ENTRY_ID"],
    "tipo": e["TIPO"],
    "texto": e["TEXTO"],
    "ts": e["TS"],
    "provenance": "auto_capture",
    "hash_prev": e["PREV_HASH"],
}
if e["CLAIM_ID"]:
    entry["claim_id"] = e["CLAIM_ID"]
if e["CONTEXTO"]:
    with open(e["CONTEXTO"]) as f:
        entry["contexto"] = f.read()[:500]
print(json.dumps(entry, ensure_ascii=False))
' >> "$LEDGER"

# Verificar append-only (la ultima linea debe contener este entry_id)
if ! tail -1 "$LEDGER" | grep -q "$ENTRY_ID"; then
  echo "ERROR: ledger append verification failed" >&2
  exit 1
fi

echo "Capturado: $ENTRY_ID ($TIPO)"
