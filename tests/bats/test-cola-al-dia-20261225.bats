#!/usr/bin/env bats
# Ref: docs/specs/SE-500-merge-conflict-firma-al-fusionar.spec.md
# Coherencia de la cola de sesiones (S27, S32) con el registro de planificación
# que construye scripts/planning-view.py. Lee la vista (base + fragmentos). Una
# comprobación exige que siga sin consolidar mientras S32 lo declare pendiente.

setup() {
  set -uo pipefail
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  VIEW_PY="$ROOT/scripts/planning-view.py"
  STATE="$BATS_TEST_TMPDIR/state.json"
  FIXTURE="$BATS_TEST_TMPDIR/fixture.json"
  python3 "$VIEW_PY" --root "$ROOT" state > "$STATE"
}

teardown() {
  rm -f "$STATE" "$FIXTURE"
}

session_action() { # <estado> <ID de sesión>
  jq -r --arg s "$2" '.route.session_plan[]? | select(.id==$s) | .action' "$1"
}

# Specs cuya nota las declara en la cola S27 y que el texto de S27 no nombra.
unexplained_in_s27() { # <estado>
  local action id missing=""
  jq -e . "$1" >/dev/null 2>&1 || return 2
  action="$(session_action "$1" S27)"
  while IFS= read -r id; do
    [[ -z "$id" ]] && continue
    grep -qw -- "$id" <<<"$action" || missing="$missing $id"
  done < <(jq -r '.initiatives[] | select((.note // "") | contains("queda en la cola S27")) | .id' "$1")
  echo "${missing# }"
}

# S32 pide leer la vista antes de consolidar: el fragmento que abre
# tests/bats/se527-spec-coherence.bats tiene que seguir ahí.
not_consolidated_as_claimed() { # <estado> <raíz>
  jq -e . "$1" >/dev/null 2>&1 || return 2
  [[ "$(session_action "$1" S32)" != *"antes de consolidar"* ]] && return 0
  [[ -f "$2/docs/propuestas/planning.d/SE-527.json" ]]
}

# Sesiones que hablan de suites que citan la planificación sin la orden que las lista.
uncounted_suites() { # <estado>
  jq -r '.route.session_plan[]?
    | select(.action | test("suites que citan"))
    | select(.action | contains("git grep -l") | not)
    | .id' "$1"
}

# El fragmento público atribuye la aprobación al rol, con fecha, nunca a un nombre.
approval_by_role() { # <fragmento>
  jq -e '.approval | test("^Operadora [0-9]{4}-[0-9]{2}-[0-9]{2}: .")' "$1" >/dev/null
}

fixture() { # <acción S27> <acción S32>
  jq -n --arg a "$1" --arg b "$2" '{
    initiatives: [{id: "SE-900", note: "el resto queda en la cola S27"}],
    route: {session_plan: [{id: "S27", action: $a}, {id: "S32", action: $b}]}
  }' > "$FIXTURE"
}

@test "la vista de planificación trae la cola de sesiones" {
  run jq -e '.route.session_plan | length > 0' "$STATE"
  [ "$status" -eq 0 ]
}

@test "si S32 pide leer la vista antes de consolidar, no se ha consolidado" {
  run not_consolidated_as_claimed "$STATE" "$ROOT"
  [ "$status" -eq 0 ]
}

@test "cada spec cuyo resto se declara en la cola S27 aparece en el texto de S27" {
  run unexplained_in_s27 "$STATE"
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "una cifra de suites en la cola va con la orden que las cuenta" {
  run uncounted_suites "$STATE"
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "el fragmento de SE-387 atribuye la aprobación al rol, sin nombre personal" {
  run approval_by_role "$ROOT/docs/propuestas/planning.d/SE-387.json"
  [ "$status" -eq 0 ]
}

@test "negativo (reject): una aprobación atribuida a un nombre de persona" {
  jq -n '{id: "SE-900", approval: "Fulana 2026-01-01: adelante"}' > "$FIXTURE"
  run approval_by_role "$FIXTURE"
  [ "$status" -ne 0 ]
}

@test "negativo (reject): una spec declarada en S27 que el texto no nombra" {
  fixture "SE-9001: otra cosa" "nada"
  run unexplained_in_s27 "$FIXTURE"
  [ "$output" = "SE-900" ]
}

@test "negativo (fail): si S32 pide no consolidar y falta el fragmento" {
  fixture "SE-900" "hay que leer la vista antes de consolidar"
  run not_consolidated_as_claimed "$FIXTURE" "$BATS_TEST_TMPDIR"
  [ "$status" -ne 0 ]
}

@test "negativo (missing): una cifra de suites sin la orden que la cuenta" {
  fixture "SE-900" "medido con las 83 suites que citan la planificación"
  run uncounted_suites "$FIXTURE"
  [ "$output" = "S32" ]
}

@test "borde (empty): cola vacía no nombra nada y declara la spec como sin explicar" {
  jq -n '{initiatives: [{id: "SE-900", note: "queda en la cola S27"}], route: {session_plan: []}}' > "$FIXTURE"
  run unexplained_in_s27 "$FIXTURE"
  [ "$output" = "SE-900" ]
}

@test "borde (null): registro sin notas no produce falsos positivos" {
  jq -n '{initiatives: [{id: "SE-900", note: null}], route: {session_plan: []}}' > "$FIXTURE"
  run unexplained_in_s27 "$FIXTURE"
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "error: un estado nonexistent hace fallar las tres comprobaciones" {
  run unexplained_in_s27 "$BATS_TEST_TMPDIR/no-existe.json"
  [ "$status" -ne 0 ]
  run not_consolidated_as_claimed "$BATS_TEST_TMPDIR/no-existe.json" "$ROOT"
  [ "$status" -ne 0 ]
  run uncounted_suites "$BATS_TEST_TMPDIR/no-existe.json"
  [ "$status" -ne 0 ]
}
