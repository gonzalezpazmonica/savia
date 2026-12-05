#!/usr/bin/env bash
set -euo pipefail
# ci-changed-suites.sh — suites de test que la PR añade o modifica.
#
# Una suite es un .bats en cualquier carpeta de tests/ o un tests/python/test_*.py. Las borradas no salen
# (--diff-filter=AMR y comprobación de que el fichero existe). Una ruta por línea.
#
# Uso: ci-changed-suites.sh [--base <ref>] [--outside-bats]
#   --outside-bats  omite tests/bats/: esas las elige ci-select-bats.sh.

BASE_REF="origin/main"
OUTSIDE_BATS=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    --base) BASE_REF="$2"; shift 2 ;;
    --outside-bats) OUTSIDE_BATS=true; shift ;;
    *) echo "ci-changed-suites: opción desconocida: $1" >&2; exit 2 ;;
  esac
done

ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
cd "$ROOT"

# Misma base que ci-select-bats.sh: el merge-base con la rama destino.
if git rev-parse "$BASE_REF" >/dev/null 2>&1; then
  FROM=$(git merge-base HEAD "$BASE_REF" 2>/dev/null || echo "$BASE_REF")
else
  FROM="HEAD~1"
fi

git diff --name-only --diff-filter=AMR "$FROM" HEAD 2>/dev/null | while IFS= read -r f; do
  [[ -f "$f" ]] || continue
  case "$f" in
    tests/bats/*.bats) $OUTSIDE_BATS && continue; echo "$f" ;;
    tests/*.bats) echo "$f" ;;
    tests/python/test_*.py) echo "$f" ;;
  esac
done | sort -u
