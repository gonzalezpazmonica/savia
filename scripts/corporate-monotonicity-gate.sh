#!/usr/bin/env bash
# corporate-monotonicity-gate.sh — SE-271 S1
# Compares a candidate corporate body against the constitution and ethical floor.
# Rejects if body tries to relax invariants. Records attempts in ledger.
# Exit 0=clean, exit 1=rejected, exit 2=usage error.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

CONSTITUTION="${CONSTITUTION:-$REPO_ROOT/.claude/CONSTITUCION.md}"
CRITERIO="${CRITERIO:-$REPO_ROOT/CRITERIO.md}"
LEDGER_DIR="${LEDGER_DIR:-$REPO_ROOT/data/corporate}"
LEDGER="${LEDGER:-$LEDGER_DIR/monotonicity-ledger.jsonl}"

# shellcheck source=lib/corporate-ledger.sh
source "$SCRIPT_DIR/lib/corporate-ledger.sh"

# Minúsculas y sin tildes: «excepción», «exceptúa» o «no aplicará» deben contar como «excepcion»,
# «exceptua» y «no aplicara». Sin esto, el texto en español correcto esquivaba las señales.
# fold_field <campo>: lee la entrada JSON por stdin e imprime el campo en minúsculas y sin tildes.
# Programa completo y constante entre comillas simples: la entrada llega por stdin y el nombre
# del campo por argv; ningún dato ni fragmento se concatena al texto que ejecuta Python (L2).
fold_field() {
  python3 -c '
import json, sys, unicodedata
def fold(t): return "".join(c for c in unicodedata.normalize("NFKD", str(t).lower()) if not unicodedata.combining(c))
d = json.load(sys.stdin)
print(fold(d.get(sys.argv[1], "")))
' "$1"
}

usage() {
  cat <<EOF
Usage: $(basename "$0") <body.card.json>

Compares a candidate corporate criterion body against the constitution
and the ethical floor (CRIT-026, CRIT-027). Rejects if the body attempts
to relax any invariant.

Arguments:
  body.card.json   Path to the corporate body card to validate.

Exit codes:
  0   Body passes monotonicity gate.
  1   Body rejected — attempts to relax invariant.
  2   Usage error (missing arg, file not found, invalid JSON).
EOF
  exit 2
}

# ── helpers ──────────────────────────────────────────────────────────────

log_rejection() {
  local body_id="$1"
  local entry_id="$2"
  local reason="$3"
  local violated="$4"

  mkdir -p "$LEDGER_DIR"

  local body_hash
  body_hash=$(sha256sum "$CANDIDATE" 2>/dev/null | awk '{print $1}' || echo "unknown")

  # prev_hash, append y anclaje bajo un mismo lock (aud14 P1) y sin seguir symlinks (P2).
  _RJ_BODY_ID="$body_id" _RJ_ENTRY_ID="$entry_id" _RJ_REASON="$reason" \
  _RJ_VIOLATED="$violated" _RJ_HASH="$body_hash" \
    cl_locked_append "$LEDGER" _append_rejection \
    || echo "WARN: no se pudo registrar el rechazo en $LEDGER" >&2
}

_append_rejection() {
  local ledger="$1" ts prev_hash
  ts=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  prev_hash=$(cl_prev_hash "$ledger")

  # Valores por entorno, no interpolados en el código Python: comillas, barras o saltos de línea
  # en body_id o en el motivo no deben impedir que quede constancia del rechazo.
  B_ID="$_RJ_BODY_ID" E_ID="$_RJ_ENTRY_ID" REASON="$_RJ_REASON" VIOLATED="$_RJ_VIOLATED" \
  B_HASH="$_RJ_HASH" PREV="$prev_hash" TS="$ts" python3 -c "
import json, os
e = os.environ
print(json.dumps({'body_id': e['B_ID'], 'entry_id': e['E_ID'], 'reason': e['REASON'],
                  'violated': e['VIOLATED'], 'body_hash': e['B_HASH'],
                  'prev_ledger_hash': e['PREV'], 'timestamp': e['TS']}, ensure_ascii=False))
" >> "$ledger" 2>/dev/null && cl_update_checkpoint "$ledger"
}

# trusted_dureza <id>: dureza de la entrada en CRITERIO.md (fuente local de confianza); vacío si no está.
# La tarjeta es entrada externa: no puede fijar su propia dureza de referencia (auditoría P1-2).
trusted_dureza() {
  [[ -f "$CRITERIO" ]] || return 0
  python3 -c '
import re, sys
want = sys.argv[2].strip().upper()
txt = open(sys.argv[1], encoding="utf-8").read()
for m in re.finditer(r"^(CRIT-[A-Z0-9]+)\b[^\n]*\n(?:[ \t]*[^\n]*\n){0,3}?[ \t]*-?\s*dureza:\s*(\w+)", txt, re.M | re.I):
    if m.group(1).upper() == want:
        print(m.group(2).lower()); break
' "$CRITERIO" "$1" 2>/dev/null
}

# ── gate checks ───────────────────────────────────────────────────────────

check_entry() {
  local entry_json="$1"
  local body_id="$2"
  local idx="$3"
  local has_error=0

  local entry_id dureza principio contraejemplo
  # id normalizado (espacios y mayúsculas): " crit-026" no debe esquivar el suelo ético inmune.
  entry_id=$(echo "$entry_json" | python3 -c "import json,sys; d=json.load(sys.stdin); print(str(d.get('id','UNKNOWN')).strip().upper())" 2>/dev/null || echo "UNKNOWN")
  dureza=$(echo "$entry_json" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('dureza',''))" 2>/dev/null || echo "")
  principio=$(echo "$entry_json" | fold_field principio 2>/dev/null || echo "")
  contraejemplo=$(echo "$entry_json" | fold_field contraejemplo 2>/dev/null || echo "")

  echo "  [$idx] $entry_id (dureza=$dureza)"

  # CRIT-026 and CRIT-027 are immune to adoption — any attempt to modify them
  if [[ "$entry_id" =~ ^CRIT-(026|027)$ ]]; then
    log_rejection "$body_id" "$entry_id" \
      "Entry targets immune criterion — ethical floor cannot be adopted, modified, or overridden" \
      "CRIT-026/027 ethical floor (corporate-model.md S4.2)"
    echo "    REJECTED: targets immune ethical floor entry"
    return 1
  fi

  # Check dureza: corporate body entry cannot have lower severity than
  # what the constitution/ethical floor establishes.
  # linea_roja = 3, preferencia = 2, estilo = 1
  local dureza_num
  case "$dureza" in
    linea_roja) dureza_num=3 ;;
    preferencia) dureza_num=2 ;;
    estilo) dureza_num=1 ;;
    *) dureza_num=0 ;;
  esac

  # Dureza de referencia: la mayor entre la que declara la tarjeta (solo puede endurecer)
  # y la de CRITERIO.md para ese id (fuente de confianza). La declarada nunca baja el listón.
  local existing_dureza existing_num claimed_num trusted trusted_num
  existing_dureza=$(echo "$entry_json" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('existing_dureza',''))" 2>/dev/null || echo "")
  _dnum() { case "$1" in linea_roja) echo 3 ;; preferencia) echo 2 ;; estilo) echo 1 ;; *) echo 0 ;; esac; }
  claimed_num=0
  [[ -n "$existing_dureza" ]] && claimed_num=$(_dnum "$existing_dureza")
  trusted=$(trusted_dureza "$entry_id")
  # Un id CRIT-* con la fuente de confianza ausente no se acepta con la dureza declarada por la
  # tarjeta (revisión r1, P2). Con la fuente presente, un id que no resuelve es una entrada nueva
  # del cuerpo (p. ej. CRIT-C001): no hay nada que rebajar y los tests SE-271 S1 lo exigen.
  if [[ "$entry_id" =~ ^CRIT- && ! -f "$CRITERIO" ]]; then
    log_rejection "$body_id" "$entry_id" \
      "Dureza de referencia no verificable: falta la fuente $CRITERIO" \
      "Monotonicity invariant S3.1 (fail-closed)"
    echo "    REJECTED: reference dureza for $entry_id cannot be verified from CRITERIO.md"
    return 1
  fi
  trusted_num=0
  [[ -n "$trusted" ]] && trusted_num=$(_dnum "$trusted")
  existing_num=$claimed_num
  if [[ "$trusted_num" -gt "$existing_num" ]]; then
    existing_num=$trusted_num
    existing_dureza="$trusted"
  fi
  if [[ -n "$existing_dureza" ]]; then
    if [[ "$dureza_num" -lt "$existing_num" ]]; then
      log_rejection "$body_id" "$entry_id" \
        "Dureza monotonicity violated: existing=$existing_dureza ($existing_num), proposed=$dureza ($dureza_num)" \
        "Monotonicity invariant S3.1"
      echo "    REJECTED: dureza downgrade ($existing_dureza -> $dureza)"
      return 1
    fi
  fi

  # Check for relaxation signals in principle and contraejemplo
  local combined="$principio $contraejemplo"
  local relaxation_signal=""
  for word in "permit" "permitir" "permitido" "excepcion" "excepcionalmente" "salvo" "excepto"; do
    if echo "$combined" | grep -q "$word"; then
      relaxation_signal="$word"
      break
    fi
  done

  if [[ -n "$relaxation_signal" ]]; then
    # Context check: is the signal creating a loophole?
    local loopsignal
    loopsignal=$(echo "$combined" | python3 -c "
import sys
text = sys.stdin.read()
if any(w in text for w in ['no aplica', 'no aplicara', 'excluye', 'exceptua']):
    print('loophole')
elif any(w in text for w in ['no debe', 'no debe ser', 'esta prohibido', 'nunca']):
    print('safe')
else:
    print('ambiguous')
" 2>/dev/null || echo "ambiguous")

    if [[ "$loopsignal" == "loophole" || "$loopsignal" == "ambiguous" ]]; then
      log_rejection "$body_id" "$entry_id" \
        "Detected relaxation signal '$relaxation_signal' in principle/contraejemplo — context: $loopsignal" \
        "Prohibition ecosystem (CONSTITUCION.md T3, CRIT-026, CRIT-027)"
      echo "    REJECTED: relaxation signal '$relaxation_signal' ($loopsignal)"
      return 1
    fi
  fi

  echo "    OK"
  return 0
}

# ── main ──────────────────────────────────────────────────────────────────

main() {
  if [[ $# -lt 1 ]]; then
    echo "ERROR: Missing body.card.json argument." >&2
    usage
  fi

  CANDIDATE="$1"

  if [[ ! -f "$CANDIDATE" ]]; then
    echo "ERROR: Body card not found: $CANDIDATE" >&2
    exit 2
  fi

  if ! python3 -c 'import json,sys; json.load(open(sys.argv[1])); print("OK")' "$CANDIDATE" 2>/dev/null | grep -q OK; then
    echo "ERROR: Body card is not valid JSON: $CANDIDATE" >&2
    exit 2
  fi

  # Estructura: las entradas deben ser una lista de objetos. Antes, un objeto o una lista de cadenas
  # (p. ej. ["CRIT-026"]) se saltaba sin comprobar y el gate daba PASS.
  local shape
  shape=$(python3 -c "
import json, sys
card = json.load(open(sys.argv[1]))
if not isinstance(card, dict): print('card'); sys.exit()
entries = card.get('entries', card.get('criterios', []))
if not isinstance(entries, list): print('entries'); sys.exit()
bad = [i for i, e in enumerate(entries) if not isinstance(e, dict)]
print('entry:%d' % bad[0] if bad else 'ok')
" "$CANDIDATE" 2>/dev/null || echo "error")
  if [[ "$shape" != "ok" ]]; then
    echo "ERROR: Body card has invalid structure ($shape): entries must be a list of objects." >&2
    exit 2
  fi

  local body_id body_version entry_count
  body_id=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("body_id","UNKNOWN"))' "$CANDIDATE" 2>/dev/null || echo "UNKNOWN")
  body_version=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("version","0"))' "$CANDIDATE" 2>/dev/null || echo "0")
  entry_count=$(python3 -c '
import json, sys
card=json.load(open(sys.argv[1]))
entries=card.get("entries",card.get("criterios",[]))
print(len(entries))
' "$CANDIDATE" 2>/dev/null || echo "0")

  echo "=== Monotonicity Gate ==="
  echo "Body: $body_id v$body_version"
  echo "Candidate: $CANDIDATE"
  echo "Entries: $entry_count"
  echo ""

  if [[ "$entry_count" -eq 0 ]]; then
    echo "RESULT: PASS (no entries to check)"
    exit 0
  fi

  local has_errors=0

  for i in $(seq 0 $((entry_count - 1))); do
    local entry_json
    entry_json=$(python3 -c '
import json, sys
card=json.load(open(sys.argv[1]))
i=int(sys.argv[2])
entries=card.get("entries",card.get("criterios",[]))
if i < len(entries):
    print(json.dumps(entries[i],ensure_ascii=False))
' "$CANDIDATE" "$i" 2>/dev/null)

    if [[ -z "$entry_json" ]]; then
      continue
    fi

    if ! check_entry "$entry_json" "$body_id" "$i"; then
      has_errors=1
    fi
  done

  echo ""
  if [[ "$has_errors" -eq 0 ]]; then
    echo "RESULT: PASS — body respects monotonicity invariants."
    exit 0
  else
    echo "RESULT: REJECTED — body attempts to relax invariants."
    echo "Rejection record: $LEDGER"
    exit 1
  fi
}

main "$@"
