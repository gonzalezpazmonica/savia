#!/usr/bin/env bash
# twin-anonymize.sh — Genera vista N1 de un twin sin datos de organización (SPEC-169 AC-6)
# Usage: bash scripts/twin-anonymize.sh {slug} [--out docs/case-studies/{slug-anon}.twin.md]
# Exit: 0 OK | 2 ERROR
# Applies: zero-project-leakage rules (removes org name, handles, real paths)
set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="${TWIN_ROOT_DIR:-$(cd "$SCRIPT_DIR/.." && pwd)}"

SLUG="${1:-}"
[[ -z "$SLUG" ]] && { echo "Usage: twin-anonymize.sh {slug} [--out <path>]" >&2; exit 2; }

TWIN_FILE="${ROOT_DIR}/projects/${SLUG}/twin.md"
[[ ! -f "$TWIN_FILE" ]] && { echo "ERROR: twin not found: ${TWIN_FILE}" >&2; exit 2; }

# Default output path
SLUG_ANON=$(echo "$SLUG" | sed 's/[aeiouAEIOU]//g' | cut -c1-8)-anon
OUT_DIR="${ROOT_DIR}/docs/case-studies"
OUT_FILE="${OUT_DIR}/${SLUG_ANON}.twin.md"

# Parse --out override
shift
while [[ $# -gt 0 ]]; do
  case "$1" in
    --out) OUT_FILE="${2:-$OUT_FILE}"; shift 2 ;;
    *) shift ;;
  esac
done

CONTENT=$(cat "$TWIN_FILE")

# Sustitución literal (clase L4): slug, ROOT_DIR y nombres de proyecto nunca
# entran en un programa sed; viajan por argv y se escapan en python3.
#   lit <desde> <hacia> [i]   filtro stdin→stdout; «i» = sin distinguir caja
lit() {
  python3 -c '
import io, re, sys
f, t = sys.argv[1], sys.argv[2]
flags = re.IGNORECASE if len(sys.argv) > 3 and sys.argv[3] == "i" else 0
src = io.TextIOWrapper(sys.stdin.buffer, encoding="utf-8", errors="surrogateescape").read()
out = re.sub(re.escape(f), lambda _m: t, src, flags=flags) if f else src
sys.stdout.buffer.write(out.encode("utf-8", "surrogateescape"))
' "$@"
}
# anon <desde> <hacia> [i]: aplica lit a CONTENT; si falla, aborta sin escribir
anon() {
  CONTENT=$(printf '%s\n' "$CONTENT" | lit "$@") \
    || { echo "ERROR: anonymization step failed" >&2; exit 2; }
}

# ── Anonymization transformations ────────────────────────────────────────────
# 1. Replace twin_id with anon slug
anon "twin_id: \"${SLUG}\"" "twin_id: \"${SLUG_ANON}\""

# 1b. Strip absolute ROOT_DIR prefix from all paths
anon "${ROOT_DIR}/" ""
# 1c. Cualquier otra ruta absoluta de home (otro checkout, twin antiguo) → relativa
# Los segmentos pueden llevar espacios («/home/x/Proyecto Secreto/docs/…»);
# cada segmento acaba en «/», así que el texto suelto no se consume.
CONTENT=$(printf '%s\n' "$CONTENT" | python3 -c '
import io, re, sys
src = io.TextIOWrapper(sys.stdin.buffer, encoding="utf-8", errors="surrogateescape").read()
out = re.sub(r"/(?:home|Users)/(?:[^/\"\n]+/)*?(projects|docs|scripts|tests|output)/", r"\1/", src)
sys.stdout.buffer.write(out.encode("utf-8", "surrogateescape"))
') || { echo "ERROR: anonymization step failed" >&2; exit 2; }

# 2. Replace projects/{slug}/ paths with generic evidence ref
anon "projects/${SLUG}/" "case-study/"

# 3. Remove any handle-like patterns (@word)
CONTENT=$(echo "$CONTENT" | sed -E 's/@[a-z][a-z0-9_-]+/@role/g')

# 4. Replace org-specific project names loaded from local gitignored list
# Add project names (one per line) to: .claude/rules/twin-anon-projects.local.txt
LOCAL_PROJECTS_FILE="${ROOT_DIR}/.claude/rules/twin-anon-projects.local.txt"
if [[ -f "$LOCAL_PROJECTS_FILE" ]]; then
  while IFS= read -r proj || [[ -n "$proj" ]]; do
    [[ -z "$proj" || "$proj" == \#* ]] && continue
    anon "$proj" "[PROJECT]" i
  done < "$LOCAL_PROJECTS_FILE"
fi

# 5. Redact free-text blocker descriptions (keep only type hint)
# Replace specific-looking blocker text (>20 chars) with placeholder
CONTENT=$(echo "$CONTENT" | sed -E 's/(value: "[^"]{20,}")/value: "[blocker details redacted]"/g')

# 6. Strip last_refresh timestamp precision to month
CONTENT=$(echo "$CONTENT" | sed -E 's/(last_refresh: ")[0-9]{4}-([0-9]{2})-[0-9]{2}T[^"]*/\12026-\2-XX/g')

mkdir -p "$OUT_DIR"
printf '%s\n' "$CONTENT" > "$OUT_FILE"

echo "OK: anonymized twin written to ${OUT_FILE}"
exit 0
