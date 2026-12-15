#!/usr/bin/env bash
# vaults-export.sh — Export vault with confidentiality filtering and signing
# Usage: bash scripts/vaults-export.sh --vault <name> --output <dir> [--max-level N2]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIG_FILE="$ROOT/config/vaults.yaml"
VAULT_NAME=""
OUTPUT_DIR=""
MAX_LEVEL="N2"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --vault) VAULT_NAME="$2"; shift 2 ;;
    --output) OUTPUT_DIR="$2"; shift 2 ;;
    --max-level) MAX_LEVEL="$2"; shift 2 ;;
    *) shift ;;
  esac
done

if [[ -z "$VAULT_NAME" || -z "$OUTPUT_DIR" ]]; then
  echo "Usage: $0 --vault <name> --output <dir> [--max-level N2]"
  exit 1
fi

VAULT_PATH=$(grep -A5 "^  ${VAULT_NAME}:" "$CONFIG_FILE" 2>/dev/null | grep "path:" | head -1 | sed 's/.*path: *//;s/"//g' | xargs)
[[ -n "$VAULT_PATH" ]] && VAULT_PATH="$ROOT/$VAULT_PATH"

CONFIGURED_LEVEL=$(grep -A5 "^  ${VAULT_NAME}:" "$CONFIG_FILE" | grep "max_confidentiality:" | head -1 | sed 's/.*max_confidentiality: *//' | xargs)

if [[ -z "$VAULT_PATH" ]]; then
  echo "ERROR: Unknown vault: $VAULT_NAME"
  exit 1
fi

echo "=== Vault Export ==="
echo "Vault: $VAULT_NAME ($VAULT_PATH)"
echo "Max level: $MAX_LEVEL"
echo "Configured level: ${CONFIGURED_LEVEL:-N2}"
echo "Output: $OUTPUT_DIR"
echo ""

# Level hierarchy for filtering
# Fail-closed: nivel ausente o desconocido => rango 99 (nunca exportable).
level_rank() {
  case "$1" in
    N1) echo 1 ;; N2) echo 2 ;; N3) echo 3 ;; N4) echo 4 ;; N4b) echo 5 ;;
    *) echo 99 ;;
  esac
}

MAX_RANK=$(level_rank "$MAX_LEVEL")
if [[ "$MAX_RANK" -eq 99 ]]; then
  echo "ERROR: --max-level desconocido: $MAX_LEVEL (N1|N2|N3|N4|N4b)" >&2
  exit 2
fi
CFG_RANK=$(level_rank "${CONFIGURED_LEVEL:-N2}")
if [[ "$CFG_RANK" -eq 99 ]]; then
  echo "ERROR: max_confidentiality configurado no válido: ${CONFIGURED_LEVEL}" >&2
  exit 1
fi
if [[ "$MAX_RANK" -gt "$CFG_RANK" ]]; then
  echo "ERROR: --max-level $MAX_LEVEL supera el nivel configurado de la cúpula (${CONFIGURED_LEVEL:-N2})" >&2
  exit 1
fi
EXPORTED=0
FILTERED=0

mkdir -p "$OUTPUT_DIR"

# Export documents with level filtering
while IFS= read -r -d '' file; do
  rel="${file#$VAULT_PATH/}"
  # TOCTOU: el fichero pudo cambiar a enlace entre el find y ahora; se recomprueba antes de leer o copiar.
  # (Un hardlink a un fichero externo es un fichero regular y no se distingue: limitación documentada.)
  if [[ -L "$file" || ! -f "$file" ]]; then
    FILTERED=$((FILTERED + 1))
    echo "  FILTERED $rel (enlace simbólico o no regular)"
    continue
  fi
  dest="$OUTPUT_DIR/$rel"
  mkdir -p "$(dirname "$dest")"

  # Check confidentiality level in frontmatter
  # Solo dentro del frontmatter; ausente => vacío => rango 99 (filtrado).
  doc_level=$(awk 'NR==1&&$0!="---"{exit} NR>1&&$0=="---"{exit} /^confidentiality:/{print; exit}' "$file" 2>/dev/null \
    | sed 's/.*confidentiality: *//;s/[",}].*//' | xargs || true)
  doc_rank=$(level_rank "${doc_level:-}")

  if [[ "$doc_rank" -le "$MAX_RANK" ]]; then
    cp "$file" "$dest"
    EXPORTED=$((EXPORTED + 1))
  else
    FILTERED=$((FILTERED + 1))
    echo "  FILTERED $rel (level ${doc_level:-sin clasificar} > $MAX_LEVEL)"
  fi
done < <(find "$VAULT_PATH" -type f -name "*.md" -not -path "*/.git/*" -print0 2>/dev/null)

# Los enlaces simbólicos nunca se exportan: su destino puede estar fuera de la cúpula y declarar N1.
while IFS= read -r -d '' link; do
  FILTERED=$((FILTERED + 1))
  echo "  FILTERED ${link#$VAULT_PATH/} (enlace simbólico)"
done < <(find "$VAULT_PATH" -type l -name "*.md" -not -path "*/.git/*" -print0 2>/dev/null)

# Generate manifest
cat > "$OUTPUT_DIR/.vault-manifest.yaml" << MANIFEST
source_vault: $VAULT_NAME
source_instance: $(hostname 2>/dev/null || echo "unknown")
exported_at: $(date -u +%Y-%m-%dT%H:%M:%SZ)
max_level: $MAX_LEVEL
documents_exported: $EXPORTED
documents_filtered: $FILTERED
MANIFEST

echo ""
echo "=== Export Complete ==="
echo "Exported: $EXPORTED documents"
echo "Filtered: $FILTERED (above level $MAX_LEVEL)"
echo "Manifest: $OUTPUT_DIR/.vault-manifest.yaml"
