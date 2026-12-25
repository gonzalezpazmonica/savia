#!/usr/bin/env bats
# Ref: docs/specs/SE-500-merge-conflict-firma-al-fusionar.spec.md
# Coherencia de la cola de sesiones (S27, S32) con el registro de planificación.
# Lee la vista (base + fragmentos), así que vale también tras consolidar.

setup() {
  set -uo pipefail
  ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  STATE="$BATS_TEST_TMPDIR/state.json"
  python3 "$ROOT/scripts/planning-view.py" --root "$ROOT" state > "$STATE"
}

session_action() { # <ID de sesión>
  jq -r --arg s "$1" '.route.session_plan[]? | select(.id==$s) | .action' "$STATE"
}

@test "la vista de planificación trae la cola de sesiones" {
  run jq -e '.route.session_plan | length > 0' "$STATE"
  [ "$status" -eq 0 ]
}

@test "si S32 pide leer la vista antes de consolidar, no se ha consolidado" {
  action="$(session_action S32)"
  if [[ "$action" == *"antes de consolidar"* ]]; then
    # Fragmento que abre directamente tests/bats/se527-spec-coherence.bats.
    [ -f "$ROOT/docs/propuestas/planning.d/SE-527.json" ]
  fi
}

@test "cada spec cuyo resto se declara en la cola S27 aparece en el texto de S27" {
  action="$(session_action S27)"
  missing=""
  while IFS= read -r id; do
    [[ -z "$id" ]] && continue
    grep -qw -- "$id" <<<"$action" || missing="$missing $id"
  done < <(jq -r '.initiatives[] | select((.note // "") | contains("queda en la cola S27")) | .id' "$STATE")
  echo "sin explicar en S27:$missing"
  [ -z "$missing" ]
}

@test "una cifra de suites en la cola va con la orden que las cuenta" {
  run jq -r '.route.session_plan[]?
    | select(.action | test("suites que citan"))
    | select(.action | contains("git grep -l") | not)
    | .id' "$STATE"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
