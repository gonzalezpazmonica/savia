#!/usr/bin/env bash
set -euo pipefail
# ci-changed-suites.sh — suites de test que la PR añade o modifica, más las que juzgan el repo entero
# (scripts/ci-global-suites.txt), que salen siempre.
#
# Una suite es un .bats en cualquier carpeta de tests/ o un tests/python/test_*.py. Las borradas no salen
# (--diff-filter=AMR y comprobación de que el fichero existe). Una ruta por línea.
#
# Uso: ci-changed-suites.sh [--base <ref>] [--outside-bats]
#   --outside-bats  omite tests/bats/: esas las elige ci-select-bats.sh.
#   --nul           separa las rutas con NUL en vez de salto de línea (rutas con saltos de línea no se fragmentan).

BASE_REF="origin/main"
OUTSIDE_BATS=false
NUL=false
while [[ $# -gt 0 ]]; do
  case "$1" in
    --base) BASE_REF="$2"; shift 2 ;;
    --outside-bats) OUTSIDE_BATS=true; shift ;;
    --nul) NUL=true; shift ;;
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

# -z: las rutas llegan como registros NUL; un nombre con salto de línea no se parte en fragmentos.
LISTA=$(mktemp) || exit 2
PROPIAS=$(mktemp) || exit 2
trap 'rm -f "$LISTA" "$PROPIAS"' EXIT
git diff -z --name-only --diff-filter=AMR "$FROM" HEAD > "$LISTA" 2>/dev/null || {
  echo "ci-changed-suites: git diff falló" >&2; exit 2; }
while IFS= read -r -d '' f; do
  [[ -f "$f" ]] || continue
  case "$f" in
    tests/bats/*.bats) $OUTSIDE_BATS && continue ;;
    tests/*.bats) ;;
    tests/python/test_*.py) ;;
    *) continue ;;
  esac
  printf '%s\0' "$f"
done < "$LISTA" > "$PROPIAS"

# Las suites que juzgan el repo entero salen siempre. Una que no exista sale igual: ci-run-suites.sh la da
# por fallo. Sin lista no hay globales (repos de juguete), salvo que la base la tuviera: borrarla no vale.
GLOBALES="scripts/ci-global-suites.txt"
if [[ -f "$GLOBALES" ]]; then
  while read -r tipo suite resto || [[ -n "$tipo" ]]; do
    case "$tipo" in
      ''|'#'*|local) continue ;;
      global) ;;
      *) echo "ci-changed-suites: línea no válida en $GLOBALES: $tipo $suite" >&2; exit 2 ;;
    esac
    [[ -n "$suite" ]] || { echo "ci-changed-suites: «global» sin suite en $GLOBALES" >&2; exit 2; }
    [[ "$suite" == tests/bats/* ]] && $OUTSIDE_BATS && continue
    printf '%s\0' "$suite"
  done < "$GLOBALES" >> "$PROPIAS"
elif git cat-file -e "$FROM:$GLOBALES" 2>/dev/null; then
  echo "ci-changed-suites: falta $GLOBALES y la base la tenía" >&2; exit 2
fi

sort -z -u "$PROPIAS" | {
  if $NUL; then cat; else tr '\0' '\n'; fi
}
