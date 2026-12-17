#!/usr/bin/env bash
# learning-federate.sh — SCL-002/007: consume y comparte lecciones aprendidas
# de la cúpula SaviaLearning.
#
# - Import (SCL-002): trae una lección de la cúpula como propuesta local
#   INFERRED (shadow, sin efecto), pendiente de human_authored. NUNCA auto-activa.
# - Share (SCL-007): envía una lección a un dome remoto vía A2A (/share) —
#   federación cross-instancia real entre servidores SaviaVaults.
#
# Usage:
#   learning-federate.sh --list                       # lista lecciones locales
#   learning-federate.sh --import <id> [--output-dir] # importa como INFERRED
#   learning-federate.sh --share <id> --to <url> [--token] [--allow-confidentiality N2]
#                                       # push a dome remoto (solo N1 por defecto)
#   learning-federate.sh --search-remote --url <url> --query <q>  # busca en remoto
#
# Exit codes: 0 ok, 1 ya existe, 2 usage, 3 no encontrado/fail
#
# Ref: docs/specs/SCL-002-cupula-aprendizaje.spec.md,
#      docs/specs/SCL-007-federacion-crossdome.spec.md
# PURE_BASH — sin bindings de frontend.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

VAULT="${SCL_VAULT_DIR:-$ROOT/vaults/SaviaLearning}"
OUTPUT_DIR="${SCL_PROPOSALS_DIR:-$ROOT/docs/learning-proposals}"
LIST_ONLY=false
IMPORT_ID=""
SHARE_ID=""
REMOTE_URL=""
REMOTE_TOKEN=""
SEARCH_REMOTE=false
REMOTE_QUERY=""
ALLOW_CONF="N1"   # nivel máximo exportable; N2 exige --allow-confidentiality N2

usage() {
  sed -n '2,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
  exit 2
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --from-vault) VAULT="$2"; shift 2 ;;
    --output-dir) OUTPUT_DIR="$2"; shift 2 ;;
    --list) LIST_ONLY=true; shift ;;
    --import) IMPORT_ID="$2"; shift 2 ;;
    --share) SHARE_ID="$2"; shift 2 ;;
    --to) REMOTE_URL="$2"; shift 2 ;;
    --token) REMOTE_TOKEN="$2"; shift 2 ;;
    --search-remote) SEARCH_REMOTE=true; shift ;;
    --url) REMOTE_URL="$2"; shift 2 ;;
    --query) REMOTE_QUERY="$2"; shift 2 ;;
    --allow-confidentiality) ALLOW_CONF="${2:-}"; shift 2 ;;
    -h|--help) usage ;;
    *) shift ;;
  esac
done

# IDs: allowlist estricta, sin separadores ni '..' (AUD14: path traversal).
valid_id() {
  [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] && [[ "$1" != *..* ]]
}
for _idv in "$SHARE_ID" "$IMPORT_ID"; do
  if [[ -n "$_idv" ]] && ! valid_id "$_idv"; then
    echo "ERROR: id inválido (solo [A-Za-z0-9._-], sin '..'): $_idv" >&2
    exit 2
  fi
done
case "$ALLOW_CONF" in
  N1|N2) ;;
  *) echo "ERROR: --allow-confidentiality solo admite N1 o N2" >&2; exit 2 ;;
esac

# Normaliza a una sola línea sin caracteres de control (CR, LF, NEL, LS, PS).
yt() {
  python3 -c '
import re, sys
print(re.sub(r"[\x00-\x1f\x7f\x85\u2028\u2029]+", " ", sys.argv[1]).strip())' "$1"
}
# Escalar YAML seguro: texto llano solo si no tiene sintaxis YAML (sin ':',
# '#', comillas, corchetes...); si no, entrecomillado JSON (YAML válido).
yq() {
  python3 -c '
import json, re, sys
v = sys.argv[1]
print(v if re.fullmatch(r"[A-Za-z0-9_][A-Za-z0-9_./ -]*", v) else json.dumps(v, ensure_ascii=False))' "$(yt "$1")"
}

# ── SCL-009: resolver URL desde el registry si no se pasó --url/--to ────────
# Requisito de URL SOLO para modos remotos (--share/--search-remote). Los modos
# locales (--list/--import) leen la cúpula local y no necesitan REMOTE_URL.
if { $SEARCH_REMOTE || [[ -n "$SHARE_ID" ]]; } && [[ -z "$REMOTE_URL" ]]; then
  REG="${SCL_FEDERATION_REGISTRY:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.savia-vault/federation.json}"
  if [[ -f "$REG" ]]; then
    REMOTE_URL=$(python3 - "$REG" <<'PYEOF'
import json, sys, os
try:
    data = json.load(open(sys.argv[1]))
    for d in data:
        if d.get('status') == 'healthy' and d.get('url'):
            print(d['url']); sys.exit(0)
except Exception:
    pass
print('')
PYEOF
    )
  fi
  if [[ -z "$REMOTE_URL" ]]; then
    echo "ERROR: no --url/--to y ninguna instancia healthy en el registry — usa federation-discover.sh --check" >&2
    exit 2
  fi
fi

# ── Modo search-remote (SCL-007): busca en un dome remoto via /search ──
if $SEARCH_REMOTE; then
  [[ -z "$REMOTE_URL" || -z "$REMOTE_QUERY" ]] && { echo "ERROR: --url y --query requeridos con --search-remote" >&2; exit 2; }
  AUTH=(); [[ -n "$REMOTE_TOKEN" ]] && AUTH=(-H "Authorization: Bearer $REMOTE_TOKEN")
  RESP=$(curl -s --max-time 8 "${AUTH[@]}" "$REMOTE_URL/search?q=$(python3 -c "import urllib.parse,sys;print(urllib.parse.quote(sys.argv[1]))" "$REMOTE_QUERY")&maxResults=5" 2>/dev/null) || true
  if [[ -z "$RESP" ]]; then echo "ERROR: no response de $REMOTE_URL" >&2; exit 3; fi
  echo "=== Lecciones del dome remoto: $REMOTE_URL ==="
  echo "$RESP" | python3 -c "
import json,sys
try:
    d=json.load(sys.stdin)
    for r in d.get('results',[]):
        if 'learning/' in r.get('path',''):
            print(f\"- {r['path']} (score {r.get('score',0):.2f})\")
except Exception as e:
    print('ERROR parsing:', e)" 2>&1
  exit 0
fi

[[ -d "$VAULT" ]] || { echo "ERROR: vault not found: $VAULT" >&2; exit 3; }
LEARN_DIR="$VAULT/learning"
[[ -d "$LEARN_DIR" ]] || { echo "ERROR: no learning dir in vault: $LEARN_DIR" >&2; exit 3; }
# El fichero resuelto (sin symlinks) debe vivir dentro de learning/ (AUD14).
in_learn_dir() {
  local real base
  real=$(realpath -e -- "$1" 2>/dev/null) || return 1
  base=$(realpath -e -- "$LEARN_DIR") || return 1
  [[ "$real" == "$base"/* ]]
}

# ── Modo share (SCL-007): envía una lección a un dome remoto via /share ──
if [[ -n "$SHARE_ID" ]]; then
  [[ -z "$REMOTE_URL" ]] && { echo "ERROR: --to <url> requerido con --share" >&2; exit 2; }
  SRC="$LEARN_DIR/${SHARE_ID}.md"
  [[ -f "$SRC" ]] || { echo "ERROR: lesson not found: $SHARE_ID" >&2; exit 3; }
  in_learn_dir "$SRC" || { echo "ERROR: lección fuera de learning/ (symlink): $SHARE_ID" >&2; exit 3; }
  # Política de exportación (AUD14 P1), fail-closed: sin campo o nivel
  # desconocido => no exportable. N2 solo con opt-in explícito; N3+ nunca.
  # Campo duplicado/ambiguo (también con sangría) => no exportable.
  NCONF=$(grep -cE '^[[:space:]]*confidentiality[[:space:]]*:' "$SRC" || true)
  [[ "$NCONF" -le 1 ]] || { echo "ERROR: confidentiality duplicada/ambigua ($NCONF) — no exportable" >&2; exit 3; }
  CONF=$(grep -m1 '^confidentiality:' "$SRC" | sed 's/^confidentiality:[[:space:]]*//' | tr -d '\r ')
  case "$CONF" in
    N1) ;;
    N2) [[ "$ALLOW_CONF" == "N2" ]] || { echo "ERROR: lección N2 no exportable sin --allow-confidentiality N2" >&2; exit 3; } ;;
    *) echo "ERROR: confidencialidad '${CONF:-ausente}' no exportable (solo N1, o N2 con opt-in)" >&2; exit 3 ;;
  esac
  CONTENT=$(cat "$SRC")
  PAYLOAD=$(python3 -c "import json,sys;print(json.dumps({'path':'learning/'+sys.argv[2]+'.md','content':sys.argv[1]}))" "$CONTENT" "$SHARE_ID")
  AUTH=(); [[ -n "$REMOTE_TOKEN" ]] && AUTH=(-H "Authorization: Bearer $REMOTE_TOKEN")
  RESP=$(curl -s --max-time 8 -X POST "${AUTH[@]}" -H 'Content-Type: application/json' \
    -d "$PAYLOAD" "$REMOTE_URL/share" 2>/dev/null) || true
  if echo "$RESP" | grep -q '"path"'; then
    echo "SHARED: learning/${SHARE_ID}.md → $REMOTE_URL"
    echo "source_dome: SaviaLearning"
    exit 0
  fi
  echo "ERROR: share fallo — respuesta: ${RESP:-sin respuesta}" >&2
  exit 3
fi

if $LIST_ONLY; then
  echo "=== Lecciones aprendidas disponibles en la cúpula ==="
  for f in "$LEARN_DIR"/*.md; do
    [[ -f "$f" ]] || continue
    id=$(grep -m1 '^  id: ' "$f" | sed 's/^  id: //')
    life=$(grep -m1 '^  lifecycle: ' "$f" | sed 's/^  lifecycle: //')
    prov=$(grep -m1 '^  provenance: ' "$f" | sed 's/^  provenance: //')
    target=$(grep -m1 '^  target: ' "$f" | sed 's/^  target: //')
    echo "- ${id} [${life}/${prov}] target=${target}"
  done
  exit 0
fi

# ── Import a specific lesson as local INFERRED proposal ──
if [[ -z "$IMPORT_ID" ]]; then
  echo "ERROR: --import <id> required (use --list para ver ids)" >&2
  exit 2
fi
SRC="$LEARN_DIR/${IMPORT_ID}.md"
[[ -f "$SRC" ]] || { echo "ERROR: lesson not found: $IMPORT_ID" >&2; exit 3; }
in_learn_dir "$SRC" || { echo "ERROR: lección fuera de learning/ (symlink): $IMPORT_ID" >&2; exit 3; }

# Extraer campos de la nota de cúpula
ORIGIN=$(grep -m1 '^  origin: ' "$SRC" | sed 's/^  origin: //')
TRIGGER=$(grep -m1 '^  trigger: ' "$SRC" | sed 's/^  trigger: //')
TARGET=$(grep -m1 '^  target: ' "$SRC" | sed 's/^  target: //')
EHASH=$(grep -m1 '^  evidence_hash: ' "$SRC" | sed 's/^  evidence_hash: //')
CRITERION_ID=$(grep -m1 '^  criterion_id: ' "$SRC" | sed 's/^  criterion_id: //' || true)
DIAG=$(sed -n '/^## Diagnóstico/,/^## Cambio propuesto/p' "$SRC" | grep -v '^##' | grep -v '^$' | head -2 | tr '\n' ' ' | sed 's/  */ /g')
CHANGE=$(sed -n '/^## Cambio propuesto/,/^## Origen/p' "$SRC" | grep -v '^##' | grep -v '^$' | head -2 | tr '\n' ' ' | sed 's/  */ /g')
FED_ORIGIN=$(yt "[federada de la cúpula] $ORIGIN")
DIAG=$(yt "$DIAG"); CHANGE=$(yt "$CHANGE"); TARGET_T=$(yt "$TARGET"); EHASH_T=$(yt "$EHASH")

mkdir -p "$OUTPUT_DIR"
LOCAL_FILE="$OUTPUT_DIR/${IMPORT_ID}.md"

# No duplicar si ya importada
if [[ -f "$LOCAL_FILE" ]]; then
  echo "ALREADY: $IMPORT_ID ya importada localmente"
  exit 1
fi

CREATED_UTC=$(date -u +%Y-%m-%dT%H:%M:%SZ)
cat > "$LOCAL_FILE" <<EOF
---
id: $IMPORT_ID
type: learning_proposal
provenance: INFERRED
lifecycle: proposed
origin: $(yq "$FED_ORIGIN")
trigger: $(yq "$TRIGGER")
target: $(yq "$TARGET")
criterion_id: $(yq "$CRITERION_ID")
evidence_hash: $(yq "$EHASH")
created_utc: $CREATED_UTC
federated: true
source_dome: SaviaLearning
---

# Learning Proposal $IMPORT_ID (federada)

## Origen

$FED_ORIGIN

## Evidencia

$EHASH_T (hash de la cúpula)

## Diagnóstico

$DIAG

## Cambio propuesto

$CHANGE

## Destino

$TARGET_T
EOF

echo "IMPORTED: $LOCAL_FILE"
echo "id: $IMPORT_ID"
echo "source_dome: SaviaLearning"
exit 0
