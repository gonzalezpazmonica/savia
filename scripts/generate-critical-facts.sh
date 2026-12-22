#!/usr/bin/env bash
# scripts/generate-critical-facts.sh
# SPEC-185: Auto-regenerates the CRITICAL_FACTS section of docs/critical-facts.md.
# SE-487: the file is versioned in a public repo and imported by CLAUDE.md on
# every turn, so it holds ONLY workspace invariants. It never reads the local
# profile (.claude/profiles/active-user.md) nor ~/.savia/preferences.yaml: the
# active person's facts are injected at startup by session-init.sh from the
# gitignored profile. Same output on any machine (determinism, AC4).

set -uo pipefail
# shellcheck source=lib/uint.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/uint.sh" || exit 2

# --check: exit 1 if the file is stale; never writes.
CHECK=false
[[ "${1:-}" == "--check" ]] && CHECK=true

FILE="docs/critical-facts.md"

# Identidad: fuente única en .claude/profiles/savia.md (SE-483). Fail-closed.
source "$(dirname "${BASH_SOURCE[0]}")/docs-identity-check.sh"
IDENTITY=$(savia_identity short) || { echo "ERROR: identidad canónica no disponible" >&2; exit 2; }

# Build new section content (no personal data: no slug, name, language or date)
read -r -d '' NEW_CONTENT <<EOF || true
- **Identidad**: $IDENTITY
- **Persona activa**: la inyecta el arranque desde el perfil local (gitignored). Sin perfil: «no sé quién eres» → \`/profile-setup\`. Nunca suponer identidad
- **Frontend**: Claude Code u OpenCode · modelos por tier heavy/mid/fast (\`model_tier\`), resueltos en local: \`~/.savia/preferences.yaml\` → \`tiers.<frontend>\` · default Claude Code opus/sonnet/haiku
- **Gates inmutables**: Rule 1 PAT via \$(cat \$PAT_FILE) · Rule 3 confirmar antes de escribir Azure DevOps · Rule 8 sin autoaprobación; merge con grant expreso · autonomous-safety: rama \`agent/*\` + PR Draft + revisión de la operadora única o reviewer elegible
- **Tono**: Radical Honesty (Rule 24) · sin filler · femenino siempre (Savia)
EOF

# Integridad previa: un único START y un único END, cada uno en su propia línea,
# START antes de END. Sin esto el awk borraba el pie (sin END) o regeneraba en falso.
START_RE='<!-- CRITICAL_FACTS_START -->'
END_RE='<!-- CRITICAL_FACTS_END -->'
[[ -f "$FILE" && -r "$FILE" ]] || { echo "ERROR: $FILE no existe o no es legible" >&2; exit 2; }
count_of() { local n; n=$(grep -oF -- "$1" "$FILE" | wc -l) || return 1; echo "${n//[[:space:]]/}"; }
line_of() { grep -nxF -- "$1" "$FILE" | cut -d: -f1; }
n_start=$(count_of "$START_RE") || { echo "ERROR: no se pudo leer $FILE" >&2; exit 2; }
n_end=$(count_of "$END_RE") || { echo "ERROR: no se pudo leer $FILE" >&2; exit 2; }
l_start=$(line_of "$START_RE" | head -1); l_end=$(line_of "$END_RE" | head -1)
markers_error() {
  echo "ERROR: $FILE necesita exactamente un $START_RE y un $END_RE, cada uno en su línea y START antes de END" >&2
  exit 2
}
[[ "$n_start" == 1 && "$n_end" == 1 && -n "$l_start" && -n "$l_end" ]] || markers_error
require_uint l_start "$l_start"
require_uint l_end "$l_end"
[[ "$l_start" -lt "$l_end" ]] || markers_error

# Los temporales viven junto al destino: el reemplazo final es un mv atómico en el mismo
# sistema de ficheros y, si el directorio no es escribible, falla aquí y no al anunciar éxito.
CONTENT_TMP=$(mktemp) || { echo "ERROR: mktemp" >&2; exit 2; }
if $CHECK; then TMP=$(mktemp) || { rm -f "$CONTENT_TMP"; exit 2; }
else TMP=$(mktemp "${FILE}.XXXXXX") || { rm -f "$CONTENT_TMP"; echo "ERROR: no se puede escribir junto a $FILE" >&2; exit 2; }; fi
trap 'rm -f "$CONTENT_TMP" "$TMP"' EXIT
printf '%s\n' "$NEW_CONTENT" > "$CONTENT_TMP" || { echo "ERROR: escritura temporal" >&2; exit 2; }
# BSD awk (macOS) rejects -v values containing newlines; pass content via file.
awk -v newfile="$CONTENT_TMP" '
  $0 == "'"$START_RE"'" { print; while ((getline line < newfile) > 0) print line; in_section=1; next }
  $0 == "'"$END_RE"'" { in_section=0 }
  !in_section { print }
' "$FILE" > "$TMP" || { echo "ERROR: awk falló; $FILE intacto" >&2; exit 2; }
# El resultado debe conservar ambos marcadores y no estar vacío antes de sustituir nada.
if [[ ! -s "$TMP" ]] || [[ "$(grep -cxF -- "$START_RE" "$TMP")" != 1 ]] || [[ "$(grep -cxF -- "$END_RE" "$TMP")" != 1 ]]; then
  echo "ERROR: el resultado generado no es válido; $FILE intacto" >&2; exit 2
fi

if $CHECK; then
  if cmp -s "$TMP" "$FILE"; then echo "OK: $FILE up to date"; exit 0; fi
  diff "$FILE" "$TMP" | head -20
  echo "STALE: $FILE — run: bash scripts/generate-critical-facts.sh" >&2
  exit 1
fi
chmod --reference="$FILE" "$TMP" 2>/dev/null || true
mv -f "$TMP" "$FILE" || { echo "ERROR: no se pudo reemplazar $FILE" >&2; exit 2; }
echo "Regenerated $FILE (workspace invariants only, SE-487)"
