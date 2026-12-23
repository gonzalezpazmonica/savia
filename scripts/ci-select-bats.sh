#!/usr/bin/env bash
set -euo pipefail
# ci-select-bats.sh — Dynamic BATS test selector based on changed files
#
# Usage:
#   ci-select-bats.sh [--base <ref>] [--verbose]
#
# Exit codes:
#   0 → tests selected (prints space-separated list of .bats file names)
#   1 → FULL suite needed (too many changes)
#   2 → error

ROOT="$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
BATS_DIR="$ROOT/tests/bats"
DEPS_FILE="$BATS_DIR/.deps.json"
BASE_REF="origin/main"
VERBOSE=false
FULL_THRESHOLD="${SAVIA_BATS_FULL_THRESHOLD_PCT:-30}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --base) BASE_REF="$2"; shift 2 ;;
    --verbose|-v) VERBOSE=true; shift ;;
    *) shift ;;
  esac
done

log() { $VERBOSE && echo "$@" >&2 || true; }

if [[ ! -f "$DEPS_FILE" ]]; then
  echo "ERROR: .deps.json not found. Run: bash scripts/ci-bats-deps.sh --generate" >&2
  echo "FULL"
  exit 1
fi

full() { echo "ERROR: $1" >&2; echo "FULL"; exit 1; }

# Rutas como registros NUL (git diff -z): un nombre con salto de línea no se fragmenta.
# Cualquier fallo de diff o de merge-base es FULL (antes se leía como «sin cambios»).
CHANGED_FILE=$(mktemp) || full "mktemp falló"
trap 'rm -f "$CHANGED_FILE"' EXIT
if ! git rev-parse "$BASE_REF" >/dev/null 2>&1; then
  log "WARNING: $BASE_REF not found, falling back to HEAD~1"
  git diff -z --name-only HEAD~1 > "$CHANGED_FILE" 2>/dev/null || full "git diff HEAD~1 falló"
else
  PR_BASE=$(git merge-base HEAD "$BASE_REF" 2>/dev/null) || full "sin merge-base entre HEAD y $BASE_REF"
  [[ -n "$PR_BASE" ]] || full "merge-base vacío para $BASE_REF"
  git diff -z --name-only "$PR_BASE" HEAD > "$CHANGED_FILE" 2>/dev/null || full "git diff $PR_BASE..HEAD falló"
  log "Using merge-base: $PR_BASE"
fi

if [[ ! -s "$CHANGED_FILE" ]]; then
  log "No file changes detected"
  SELECTED=$(python3 -c "import sys; import json; print(' '.join(json.load(open(sys.argv[1]))['core_tests']))" "$DEPS_FILE")
  echo "$SELECTED"
  exit 0
fi

log "Changed files:"
$VERBOSE && tr '\0' '\n' < "$CHANGED_FILE" | sed 's/^/  /' >&2

TOTAL_TESTS=$(python3 -c "import sys; import json; print(json.load(open(sys.argv[1]))['total_tests'])" "$DEPS_FILE")
SELECTED=""

while IFS= read -r -d '' file; do
  [[ -z "$file" ]] && continue

  matched=$(python3 -c "import sys
import fnmatch, json, sys
deps = json.load(open(sys.argv[1]))
f = sys.argv[2].strip()
tests = set()

if f in deps.get('mappings', {}):
    tests.update(deps['mappings'][f])

for d, dt in deps.get('dir_rules', {}).items():
    if f == d or f.startswith(d.rstrip('/') + '/'):
        tests.update(dt)

for pattern, pt in deps.get('mappings', {}).items():
    if '*' in pattern and fnmatch.fnmatchcase(f, pattern):
        tests.update(pt)

for t in sorted(tests):
    print(t)
" "$DEPS_FILE" "$file")

  if [[ -n "$matched" ]]; then
    while IFS= read -r t; do
      [[ -n "$t" ]] && SELECTED="$SELECTED $t"
    done <<< "$matched"
  fi
done < "$CHANGED_FILE"

CORE=$(python3 -c "import sys; import json; print(' '.join(json.load(open(sys.argv[1]))['core_tests']))" "$DEPS_FILE")
SELECTED="$SELECTED $CORE"

# Una suite de tests/bats/ que la PR añade o modifica se autoselecciona (el mapa de dependencias solo
# enlaza ficheros con suites que los citan). Las de fuera de tests/bats/ las ejecuta ci-run-suites.sh.
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -f "$SELF_DIR/ci-changed-suites.sh" ]]; then
  # Si el listado falla no se sabe qué suites tocó la PR: se pide la suite completa (como sin .deps.json).
  OWN_FILE=$(mktemp) || full "mktemp falló"
  trap 'rm -f "$CHANGED_FILE" "$OWN_FILE"' EXIT
  bash "$SELF_DIR/ci-changed-suites.sh" --base "$BASE_REF" --nul > "$OWN_FILE" ||
    full "ci-changed-suites.sh falló; no se puede saber qué suites tocó la PR"
  while IFS= read -r -d '' own; do
    [[ "$own" == tests/bats/* ]] || continue
    name="${own#tests/bats/}"
    # El nombre acaba en el código de un paso de CI: solo caracteres inertes; si no, suite completa.
    [[ "$name" =~ ^[A-Za-z0-9._+@-]+\.bats$ ]] || full "nombre de suite no seguro: ${name//[^[:print:]]/?}"
    SELECTED="$SELECTED $name"
  done < "$OWN_FILE"
fi

SELECTED=$(echo "$SELECTED" | tr ' ' '\n' | sort -u | tr '\n' ' ')
SELECTED="${SELECTED## }"; SELECTED="${SELECTED%% }"

SELECTED_COUNT=$(echo "$SELECTED" | wc -w)

if [[ "$SELECTED_COUNT" -eq 0 ]]; then
  log "No tests matched, running core only"
  echo "$CORE"
  exit 0
fi

if [[ "$SELECTED_COUNT" -gt $(( TOTAL_TESTS * FULL_THRESHOLD / 100 )) ]]; then
  log "Threshold: $SELECTED_COUNT/$TOTAL_TESTS tests selected (>${FULL_THRESHOLD}%)"
  echo "FULL"
  exit 1
fi

log "Selected $SELECTED_COUNT/$TOTAL_TESTS tests"
echo "$SELECTED"
