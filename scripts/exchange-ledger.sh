#!/usr/bin/env bash
# exchange-ledger.sh — Federation exchange ledger (SE-263 S6)
# Signed, hash-chained, append-only per-instance ledger.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
PROJECT=""
EXCHANGE_DIR=""

usage() {
  cat <<EOF
Usage: bash scripts/exchange-ledger.sh <command> [options]

Commands:
  append --instance ID --type TYPE --content TEXT   Append entry with hash chain
  verify --instance ID                              Verify hash chain integrity
  show --instance ID                                Display ledger

Options:
  --project DIR   Project root (default: git root)
EOF
}

CMD=""; INSTANCE_ID=""; ENTRY_TYPE=""; CONTENT=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    append|verify|show) CMD="$1"; shift ;;
    --project) PROJECT="$2"; shift 2 ;;
    --instance) INSTANCE_ID="$2"; shift 2 ;;
    --type) ENTRY_TYPE="$2"; shift 2 ;;
    --content) CONTENT="$2"; shift 2 ;;
    --help|-h) usage; exit 0 ;;
    *) shift ;;
  esac
done

[[ -z "$CMD" ]] && { usage >&2; exit 1; }
[[ -z "$INSTANCE_ID" ]] && { echo "ERROR: --instance required" >&2; exit 1; }

if [[ -n "$PROJECT" ]]; then
  ROOT="$PROJECT"
fi
if [[ ! "$INSTANCE_ID" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ || "$INSTANCE_ID" == *..* ]]; then
  echo "ERROR: --instance inválido (solo [A-Za-z0-9._-], sin '..' ni '/')" >&2
  exit 1
fi
EXCHANGE_DIR="$ROOT/coordinacion/exchange"

LEDGER="$EXCHANGE_DIR/${INSTANCE_ID}.jsonl"
mkdir -p "$EXCHANGE_DIR"

cmd_append() {
  [[ -z "$ENTRY_TYPE" ]] && { echo "ERROR: --type required" >&2; exit 1; }
  local ts prev_hash
  # Sección crítica: leer la punta, calcular y añadir bajo el mismo bloqueo.
  exec 9>"$EXCHANGE_DIR/.${INSTANCE_ID}.lock" || { echo "ERROR: lock" >&2; exit 1; }
  flock 9 || { echo "ERROR: no se pudo bloquear el ledger" >&2; exit 1; }
  ts=$(date -Iseconds)

  if [[ -f "$LEDGER" ]]; then
    prev_hash=$(tail -1 "$LEDGER" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('hash',''))" 2>/dev/null || echo "genesis")
  else
    prev_hash="genesis"
  fi

  local entry_hash
  entry_hash=$(echo -n "${ts}${INSTANCE_ID}${ENTRY_TYPE}${CONTENT}${prev_hash}" | sha256sum | awk '{print $1}')

  # L2: programa constante; los datos llegan solo por argv.
  python3 -I - "$ts" "$INSTANCE_ID" "$ENTRY_TYPE" "$CONTENT" "$prev_hash" "$entry_hash" <<'PY' >> "$LEDGER"
import json, sys
ts, instance, entry_type, content, prev_hash, entry_hash = sys.argv[1:7]
entry = {
    'ts': ts,
    'instance': instance,
    'type': entry_type,
    'content': content,
    'prev_hash': prev_hash,
    'hash': entry_hash
}
print(json.dumps(entry))
PY

  echo "Appended: $LEDGER (hash=$entry_hash)"
}

cmd_verify() {
  [[ ! -f "$LEDGER" ]] && { echo "VERIFY: no ledger for $INSTANCE_ID"; exit 0; }

  [[ ! -s "$LEDGER" ]] && { echo "VERIFY: ledger vacío para $INSTANCE_ID (truncado?)"; echo "VERIFY: chain BROKEN"; exit 1; }
  local prev_hash="genesis" line=0 broken=0
  while IFS= read -r entry; do
    line=$((line + 1))
    local e_prev
    e_prev=$(echo "$entry" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('prev_hash',''))" 2>/dev/null || echo "")
    [[ "$e_prev" != "$prev_hash" ]] && { echo "BROKEN chain at line $line: expected $prev_hash, got $e_prev"; broken=1; }

    local e_hash e_calc
    e_hash=$(echo "$entry" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('hash',''))" 2>/dev/null || echo "")
    # Recalcular con la misma serialización que append: ts+instance+type+content+prev_hash.
    e_calc=$(echo "$entry" | python3 -c "
import json,sys,hashlib
d=json.load(sys.stdin)
s=''.join(str(d.get(k,'')) for k in ('ts','instance','type','content','prev_hash'))
print(hashlib.sha256(s.encode()).hexdigest())" 2>/dev/null || echo "")
    [[ -z "$e_calc" || "$e_calc" != "$e_hash" ]] && { echo "BROKEN hash at line $line: entry hash does not match its content"; broken=1; }
    prev_hash="$e_hash"
  done < "$LEDGER"

  if [[ "$broken" -eq 0 ]]; then
    echo "VERIFY: chain INTACT ($line entries)"
  else
    echo "VERIFY: chain BROKEN"
    exit 1
  fi
}

cmd_show() {
  [[ ! -f "$LEDGER" ]] && { echo "No ledger for $INSTANCE_ID"; exit 0; }
  cat "$LEDGER"
}

case "$CMD" in
  append) cmd_append ;;
  verify) cmd_verify ;;
  show)   cmd_show ;;
esac
