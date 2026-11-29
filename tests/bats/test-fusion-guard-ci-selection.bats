#!/usr/bin/env bats
# test-fusion-guard-ci-selection.bats — la CI tiene que ejecutar los tests del analizador de fusiones.
# Ref: revisión r2 de agent/fix-20261128-fusion-sin-rodeos, P1-1.
#
# La CI solo ejecuta lo que scripts/ci-select-bats.sh elige, y solo elige suites de tests/bats/.
# Si una PR toca el analizador (scripts/lib/merge_path_guard.py), el hook que lo llama o los gates
# de memoria y de estándares, la suite que los prueba tiene que salir en la selección y vivir en
# tests/bats/. Si no, un analizador rebajado pasaría la CI en verde.
#
# Se usa el mapa real (ci-bats-deps.sh --generate sobre tests/bats/) dentro de un repo git
# sintético donde solo cambia el fichero de autoridad, con el mismo umbral que la CI (50 %).

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
DEPS_SCRIPT="$REPO_ROOT/scripts/ci-bats-deps.sh"
SELECT_SCRIPT="$REPO_ROOT/scripts/ci-select-bats.sh"
DEPS_FILE="$REPO_ROOT/tests/bats/.deps.json"

setup() {
  cd "$REPO_ROOT"
  bash "$DEPS_SCRIPT" --generate >/dev/null
  FIX="$(mktemp -d)"
  mkdir -p "$FIX/tests/bats"
  cp "$DEPS_FILE" "$FIX/tests/bats/.deps.json"
  git -C "$FIX" init -q
  git -C "$FIX" config user.email t@t
  git -C "$FIX" config user.name t
  git -C "$FIX" add -A
  git -C "$FIX" commit -q -m base
  BASE="$(git -C "$FIX" rev-parse HEAD)"
}

teardown() {
  cd "$REPO_ROOT"
  [[ -n "${FIX:-}" && -d "$FIX" ]] && rm -rf "$FIX"
  return 0
}

# selected_for <fichero cambiado> — imprime la selección de la CI cuando solo cambia ese fichero.
selected_for() {
  mkdir -p "$FIX/$(dirname "$1")"
  echo "# cambio" > "$FIX/$1"
  git -C "$FIX" add -A
  git -C "$FIX" commit -q -m cambio
  run env SAVIA_BATS_FULL_THRESHOLD_PCT=50 bash -c 'cd "$1" && bash "$2" --base "$3"' _ "$FIX" "$SELECT_SCRIPT" "$BASE"
}

# assert_selects <fichero cambiado> <suite> — la suite existe en tests/bats/ y la CI la elige.
assert_selects() {
  [ -f "$REPO_ROOT/tests/bats/$2" ]
  selected_for "$1"
  [ "$status" -eq 0 ]
  [[ " $output " == *" $2 "* ]]
}

@test "cambiar el analizador de fusiones elige test-merge-path-guard.bats" {
  assert_selects "scripts/lib/merge_path_guard.py" "test-merge-path-guard.bats"
}

@test "cambiar el hook validate-bash-global elige test-merge-path-guard.bats" {
  assert_selects ".claude/hooks/validate-bash-global.sh" "test-merge-path-guard.bats"
}

@test "cambiar el gate de memoria verificada elige test-memory-verified-gate.bats" {
  assert_selects ".claude/hooks/memory-verified-gate.sh" "test-memory-verified-gate.bats"
}

@test "cambiar el gate de estándares elige la suite del escáner de la base" {
  assert_selects "scripts/standards-compliance-gate.sh" "test-standards-compliance-gate-base-scanner.bats"
}

@test "cambiar la propia suite del analizador la elige" {
  assert_selects "tests/bats/test-merge-path-guard.bats" "test-merge-path-guard.bats"
}

@test "las tres suites ya no viven fuera de tests/bats/" {
  [ ! -e "$REPO_ROOT/tests/test-merge-path-guard.bats" ]
  [ ! -e "$REPO_ROOT/tests/test-memory-verified-gate.bats" ]
  [ ! -e "$REPO_ROOT/tests/test-standards-compliance-gate-base-scanner.bats" ]
}

@test "un cambio ajeno no arrastra la suite del analizador" {
  selected_for "docs/ajeno.md"
  [ "$status" -eq 0 ]
  [[ " $output " != *" test-merge-path-guard.bats "* ]]
}

# HOLD r3 P2-1: bordes del selector (calidad SPEC-055). Si el selector no puede decidir, la CI
# ejecuta todo (FULL, rc 1): nunca deja fuera la suite del analizador.
@test "seguridad: el selector declara set -euo pipefail" {
  run grep -c 'set -euo pipefail' "$SELECT_SCRIPT"
  [ "$status" -eq 0 ]
  [ "$output" -ge 1 ]
}

@test "missing .deps.json: el selector falla hacia FULL (fail-closed)" {
  git -C "$FIX" rm -q tests/bats/.deps.json
  git -C "$FIX" commit -q -m "sin mapa"
  run bash -c 'cd "$1" && bash "$2" --base "$3"' _ "$FIX" "$SELECT_SCRIPT" "$BASE"
  [ "$status" -ne 0 ]
  [[ "$output" == *"FULL"* ]]
}

@test "boundary: con umbral 0 % un cambio en el analizador falla hacia FULL" {
  mkdir -p "$FIX/scripts/lib"
  echo "# cambio" > "$FIX/scripts/lib/merge_path_guard.py"
  git -C "$FIX" add -A
  git -C "$FIX" commit -q -m cambio
  run env SAVIA_BATS_FULL_THRESHOLD_PCT=0 bash -c 'cd "$1" && bash "$2" --base "$3"' _ "$FIX" "$SELECT_SCRIPT" "$BASE"
  [ "$status" -ne 0 ]
  [[ "$output" == "FULL" ]]
}

@test "edge: empty diff (sin cambios) no falla y no elige la suite del analizador" {
  run env SAVIA_BATS_FULL_THRESHOLD_PCT=50 bash -c 'cd "$1" && bash "$2" --base "$3"' _ "$FIX" "$SELECT_SCRIPT" "$BASE"
  [ "$status" -eq 0 ]
  [[ " $output " != *" test-merge-path-guard.bats "* ]]
}

@test "edge: base nonexistent, usa HEAD~1 y sigue eligiendo la suite del analizador" {
  mkdir -p "$FIX/scripts/lib"
  echo "# cambio" > "$FIX/scripts/lib/merge_path_guard.py"
  git -C "$FIX" add -A
  git -C "$FIX" commit -q -m cambio
  run env SAVIA_BATS_FULL_THRESHOLD_PCT=50 bash -c 'cd "$1" && bash "$2" --base no-existe' _ "$FIX" "$SELECT_SCRIPT"
  [ "$status" -eq 0 ]
  [[ " $output " == *" test-merge-path-guard.bats "* ]]
}
