#!/usr/bin/env bash
set -uo pipefail
# Mutación de tests/test-ci-select-suites-propias.bats: cada mutante debe hacer fallar la suite.
# Uso: ci-selector-propias-mutantes.sh <directorio-de-trabajo-fuera-del-repo>
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=lib/path-contain.sh
source "$REPO/scripts/lib/path-contain.sh"
W="${1:?directorio de trabajo}"
suite=tests/test-ci-select-suites-propias.bats
survivors=0

run_mutant() { # nombre fichero sed-expr
  require_contained "$W" "$W/m" || { echo "ABORTA: $W/m sale de $W" >&2; exit 2; }
  rm -rf "$W/m"; mkdir -p "$W/m/tests" "$W/m/scripts"
  cp "$REPO/$suite" "$W/m/tests/"
  cp "$REPO"/scripts/ci-select-bats.sh "$REPO"/scripts/ci-changed-suites.sh "$REPO"/scripts/ci-run-suites.sh "$W/m/scripts/"
  sed -i -E "$3" "$W/m/scripts/$2"
  if cmp -s "$REPO/scripts/$2" "$W/m/scripts/$2"; then echo "NO-APLICA  $1"; survivors=$((survivors+1)); return; fi
  if bats "$W/m/$suite" >/dev/null 2>&1; then echo "SOBREVIVE  $1"; survivors=$((survivors+1)); else echo "MUERTO     $1"; fi
}

run_mutant "selector ignora las suites propias de tests/bats" ci-select-bats.sh 's#^if \[\[ -f "\$SELF_DIR/ci-changed-suites.sh" \]\]; then#if false; then#'
run_mutant "changed-suites incluye borradas (sin -f)" ci-changed-suites.sh 's#\[\[ -f "\$f" \]\] \|\| continue#:#; s#--diff-filter=AMR#--diff-filter=AMRD#'
run_mutant "changed-suites no mira tests/*.bats" ci-changed-suites.sh 's#^    tests/\*\.bats\) echo "\$f" ;;#    tests/NOMATCH.bats) echo "$f" ;;#'
run_mutant "changed-suites no mira tests/python" ci-changed-suites.sh 's#tests/python/test_\*\.py\) echo#tests/python/NOMATCH.py) echo#'
run_mutant "changed-suites ignora --outside-bats" ci-changed-suites.sh 's#\$OUTSIDE_BATS && continue;##'
run_mutant "changed-suites acepta cualquier .py de tests/python" ci-changed-suites.sh 's#tests/python/test_\*\.py\)#tests/python/*.py)#'
run_mutant "runner: bats skip no es fallo" ci-run-suites.sh 's#elif \$skipped; then#elif false; then#'
run_mutant "runner: bats rc ignorado" ci-run-suites.sh 's#if \[\[ \$rc -ne 0 \]\]; then#if false; then#'
run_mutant "runner: python vuelve a unittest" ci-run-suites.sh 's#-m pytest -q -rs#-m unittest#'
run_mutant "runner: python sin PYTHONPATH=scripts" ci-run-suites.sh 's#PYTHONPATH="scripts\$\{PYTHONPATH:\+:\$PYTHONPATH\}" ##'
run_mutant "runner: skip de pytest no detectado" ci-run-suites.sh "s#grep -qE '\\^SKIPPED\\|\\[0-9\\]\\+ skipped'#grep -qE '^NEVER'#"
run_mutant "changed-suites traga opciones desconocidas" ci-changed-suites.sh 's#\*\) echo "ci-changed-suites: opción desconocida: \$1" >&2; exit 2 ;;#*) shift ;;#'
require_contained "$W" "$W/m" || { echo "ABORTA: $W/m sale de $W" >&2; exit 2; }
rm -rf "$W/m"
echo "supervivientes: $survivors"
[[ $survivors -eq 0 ]]
