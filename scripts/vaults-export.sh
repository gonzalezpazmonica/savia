#!/usr/bin/env bash
# vaults-export.sh — Export vault with confidentiality filtering and signing
# Usage: bash scripts/vaults-export.sh --vault <name> --output <dir> [--max-level N2]
set -euo pipefail

# ROOT lógico (sin -P): el helper recorre esta ruta desde "/" con O_NOFOLLOW y rechaza
# cualquier ancestro enlazado; canonicalizar aquí ocultaría el enlace.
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
if [[ -n "$VAULT_PATH" ]]; then
  VAULT_PATH="$ROOT/$VAULT_PATH"
  # Nada se canonicaliza: el helper recorre la ruta absoluta con O_NOFOLLOW.
fi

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
[[ "$CFG_RANK" =~ ^[0-9]+$ ]] || CFG_RANK=99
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

# La raíz y todos sus ancestros deben ser directorios reales: un enlace haría que find
# devolviese una lista vacía con rc=0 y se emitiría manifiesto y "Export Complete".
root_rc=0
python3 -I "$ROOT/scripts/vaults-export-copy.py" --check-root "$VAULT_PATH" 2>/dev/null || root_rc=$?
if [[ "$root_rc" -eq 6 ]]; then
  echo "ERROR: falta PyYAML en python3 (python3 -I no ve los paquetes de --user); export abortado" >&2
  exit 1
fi
if [[ "$root_rc" -ne 0 ]]; then
  echo "ERROR: la raíz de la cúpula o un ancestro es un enlace simbólico o ilegible (rc=$root_rc); export abortado" >&2
  exit 1
fi

mkdir -p "$OUTPUT_DIR"

# Enumeración a fichero: si find falla a mitad, el export falla cerrado.
LIST_FILE="$(mktemp)"
LINK_FILE="$(mktemp)"
trap 'rm -f "$LIST_FILE" "$LINK_FILE"' EXIT
find_rc=0
find "$VAULT_PATH" -type f -name "*.md" -not -path "*/.git/*" -print0 > "$LIST_FILE" 2>/dev/null || find_rc=$?
if [[ "$find_rc" -ne 0 ]]; then
  echo "ERROR: la enumeración de la cúpula falló (rc=$find_rc); export abortado" >&2
  exit 1
fi
find_rc=0
find "$VAULT_PATH" -type l -name "*.md" -not -path "*/.git/*" -print0 > "$LINK_FILE" 2>/dev/null || find_rc=$?
if [[ "$find_rc" -ne 0 ]]; then
  echo "ERROR: la enumeración de enlaces falló (rc=$find_rc); export abortado" >&2
  exit 1
fi

# Export documents with level filtering
while IFS= read -r -d '' file; do
  rel="${file#$VAULT_PATH/}"
  # TOCTOU: el helper abre cada componente con O_NOFOLLOW, comprueba el tipo sobre el
  # descriptor, decide el nivel y copia desde los MISMOS bytes leídos (sin -L/awk/cp separados).
  # (Un hardlink a un fichero externo es un fichero regular y no se distingue: limitación documentada.)
  dest="$OUTPUT_DIR/$rel"
  rc=0
  doc_level=$(python3 -I "$ROOT/scripts/vaults-export-copy.py" "$VAULT_PATH" "$rel" "$dest" "$MAX_RANK" 2>/dev/null) || rc=$?
  case "$rc" in
    0) EXPORTED=$((EXPORTED + 1)) ;;
    3) FILTERED=$((FILTERED + 1)); echo "  FILTERED $rel (level ${doc_level:-sin clasificar} > $MAX_LEVEL)" ;;
    4) FILTERED=$((FILTERED + 1)); echo "  FILTERED $rel (enlace simbólico, no regular o ilegible)" ;;
    *) echo "ERROR: fallo al exportar $rel (rc=$rc); export abortado" >&2; exit 1 ;;
  esac
done < "$LIST_FILE"

# Los enlaces simbólicos nunca se exportan: su destino puede estar fuera de la cúpula y declarar N1.
while IFS= read -r -d '' link; do
  FILTERED=$((FILTERED + 1))
  echo "  FILTERED ${link#$VAULT_PATH/} (enlace simbólico)"
done < "$LINK_FILE"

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
