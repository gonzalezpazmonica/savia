#!/usr/bin/env bash
# corporate-body-validate.sh — SE-271 S2
# Validates a corporate body card (body.card.json with signature).
# Checks versioning, signatures, format compliance.
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

usage() {
  cat <<EOF
Usage: $(basename "$0") <body.card.json>

Validates a corporate criterion body card:
  - Valid JSON
  - Required fields present (body_id, name, version, issued_by,
    engagement_scope, issued_at, signature, entries)
  - Version follows semver
  - Signature authenticated: HMAC-SHA256 of the canonical card with the operator trust key
    (CORPORATE_TRUST_KEY_FILE, default ~/.savia/corporate-trust.key); no key = invalid (fail-closed)
  - Each entry has required fields (id, ambito, principio, dureza)
  - Ambito is a known domain
  - Dureza is a known value
  - issued_at is valid ISO8601

Exit codes:
  0   Body card is valid.
  1   Validation errors found.
  2   Usage error.
EOF
  exit 2
}

# ── main ──────────────────────────────────────────────────────────────────

main() {
  if [[ $# -lt 1 ]]; then
    echo "ERROR: Missing body.card.json argument." >&2
    usage
  fi

  local CARD="$1"
  local errors=0

  if [[ ! -f "$CARD" ]]; then
    echo "ERROR: File not found: $CARD" >&2
    exit 2
  fi

  echo "=== Body Card Validation ==="
  echo "Card: $CARD"
  echo ""

  # Check valid JSON
  if ! python3 -c 'import json,sys; json.load(open(sys.argv[1])); print("OK")' "$CARD" 2>/dev/null | grep -q OK; then
    echo "FAIL: Not valid JSON."
    exit 1
  fi

  # Validate top-level fields
  local TRUST_KEY="${CORPORATE_TRUST_KEY_FILE:-$HOME/.savia/corporate-trust.key}"
  local result
  result=$(python3 -c "
import json, sys, re, hmac, hashlib
from datetime import datetime

errors = []
warnings = []
card = json.load(open(sys.argv[1]))

# ── Required top-level fields ──
required = ['body_id', 'name', 'version', 'issued_by',
            'engagement_scope', 'issued_at', 'signature', 'entries']
for f in required:
    if f not in card:
        errors.append(f'MISSING_TOP_FIELD: {f}')
    elif not card[f] and f != 'signature':
        errors.append(f'EMPTY_FIELD: {f}')

# ── body_id format ──
if 'body_id' in card and card['body_id']:
    if not re.match(r'^corp-[a-z0-9_-]+$', card['body_id']):
        errors.append(f'BAD_BODY_ID: {card[\"body_id\"]} (expect corp-<slug>)')

# ── version semver ──
if 'version' in card and card['version']:
    if not re.match(r'^\d+\.\d+\.\d+$', card['version']):
        errors.append(f'BAD_VERSION: {card[\"version\"]} (expect semver X.Y.Z)')

# ── issued_at ISO8601 ──
if 'issued_at' in card and card['issued_at']:
    try:
        datetime.fromisoformat(card['issued_at'].replace('Z','+00:00'))
    except:
        errors.append(f'BAD_DATE: {card[\"issued_at\"]} (expect ISO8601)')

# ── signature ──
# Autenticación real: HMAC-SHA256 sobre el JSON canónico de la tarjeta (sin el campo
# signature) con la clave de confianza del operador (CORPORATE_TRUST_KEY_FILE, por
# defecto ~/.savia/corporate-trust.key). Sin clave legible la tarjeta NO se valida
# (fail-closed): una cadena con forma de firma no autentica a nadie.
if 'signature' in card:
    sig = card['signature']
    if not sig or not isinstance(sig, str):
        errors.append('WEAK_SIGNATURE: signature empty or not a string')
    else:
        key_path = sys.argv[2]
        key = b''
        try:
            key = open(key_path, 'rb').read().strip()
        except OSError:
            key = b''
        if not key:
            errors.append(f'NO_TRUST_KEY: sin clave de confianza legible en {key_path}; no se puede autenticar la firma')
        else:
            body = {k: v for k, v in card.items() if k != 'signature'}
            canon = json.dumps(body, sort_keys=True, separators=(',', ':'), ensure_ascii=False).encode()
            want = hmac.new(key, canon, hashlib.sha256).hexdigest()
            got = sig.strip()
            if got.lower().startswith('hmac-sha256:'):
                got = got.split(':', 1)[1]
            if not hmac.compare_digest(got.lower().encode(), want.encode()):
                errors.append('BAD_SIGNATURE: la firma no coincide con el HMAC de la tarjeta (emisor no autenticado)')

# ── engagement_scope ──
valid_scopes = ['proyecto', 'cliente', 'departamento', 'organizacion', 'producto']
if 'engagement_scope' in card and card['engagement_scope']:
    if card['engagement_scope'] not in valid_scopes:
        warnings.append(f'UNKNOWN_SCOPE: {card[\"engagement_scope\"]} (known: {valid_scopes})')

# ── entries validation ──
entries = card.get('entries', [])
if not isinstance(entries, list):
    errors.append('BAD_ENTRIES: entries must be a JSON array')
elif len(entries) == 0:
    warnings.append('EMPTY_ENTRIES: body has no entries')
else:
    known_ambitos = ['tecnicas', 'comunicacion', 'priorizacion',
                     'riesgo', 'delegacion', 'compliance']
    known_durezas = ['linea_roja', 'preferencia', 'estilo']
    for i, entry in enumerate(entries):
        if not isinstance(entry, dict):
            errors.append(f'ENTRY_{i}: not a JSON object')
            continue
        for ef in ['id', 'ambito', 'principio', 'dureza']:
            if ef not in entry or not entry[ef]:
                errors.append(f'ENTRY_{i}: missing/empty {ef}')
        if entry.get('ambito') and entry['ambito'] not in known_ambitos:
            errors.append(f'ENTRY_{i}: unknown ambito \"{entry[\"ambito\"]}\"')
        if entry.get('dureza') and entry['dureza'] not in known_durezas:
            errors.append(f'ENTRY_{i}: unknown dureza \"{entry[\"dureza\"]}\"')

# ── Output ──
for e in errors:
    print(f'FAIL: {e}')
for w in warnings:
    print(f'WARN: {w}')

print(f'ERRORS: {len(errors)}')
print(f'WARNINGS: {len(warnings)}')
sys.exit(1 if errors else 0)
" "$CARD" "$TRUST_KEY" 2>&1)
  local rc=$?

  echo "$result"

  if [[ "$rc" -ne 0 ]]; then
    local err_count
    err_count=$(echo "$result" | grep "^ERRORS:" | grep -oP '\d+' || echo "?")
    echo ""
    echo "RESULT: INVALID — $err_count validation error(s)."
    exit 1
  fi

  echo ""
  echo "RESULT: VALID — body card passes format compliance."
  exit 0
}

main "$@"
