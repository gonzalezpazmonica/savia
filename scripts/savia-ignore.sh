#!/usr/bin/env bash
# savia-ignore.sh — SE-218 S5: tool-specific exclusion layer
# Ref: docs/propuestas/SE-218-codebase-memory-patterns.md
# Usage: bash scripts/savia-ignore.sh <path>
# Exit: 0 = ignorado, 1 = no ignorado
set -uo pipefail

WORKSPACE_ROOT="${SAVIA_WORKSPACE_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
IGNORE_FILE="$WORKSPACE_ROOT/.saviaignore"
TARGET="${1:-}"

[[ -z "$TARGET" ]] && echo "Usage: savia-ignore.sh <path>" >&2 && exit 2
[[ ! -f "$IGNORE_FILE" ]] && exit 1  # sin .saviaignore: nada ignorado


# Evaluación propia contra .saviaignore (no contra .gitignore): la última regla
# que casa decide; `!patron` re-incluye, `dir/` excluye todo lo que hay dentro.
# Diferencias conocidas con gitignore (no es una implementación completa): `*` también casa `/`
# (`output/*.tsv` ignora `output/sub/x.tsv`), `dir/` casa también un fichero con ese nombre y un
# patrón anclado `/foo` no casa nunca.
_matches() {
  local pat="$1" t="$2"
  pat="${pat%/}"
  # shellcheck disable=SC2053
  [[ "$t" == $pat || "$t" == */$pat || "$t" == $pat/* || "$t" == */$pat/* ]]
}

result=1
while IFS= read -r pattern || [[ -n "$pattern" ]]; do
  [[ -z "$pattern" || "$pattern" == \#* ]] && continue
  if [[ "$pattern" == \!* ]]; then
    _matches "${pattern#!}" "$TARGET" && result=1
    continue
  fi
  _matches "$pattern" "$TARGET" && result=0
done < "$IGNORE_FILE"

exit "$result"
