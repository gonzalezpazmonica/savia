#!/usr/bin/env bats
# Coherencia del cierre de SE-511 S1 (revisión r1 de cierre-se511-s1).

setup() {
  ROOT="$BATS_TEST_DIRNAME/.."
  STATE="$ROOT/docs/propuestas/planning-state.json"
  FRAG="$ROOT/docs/propuestas/planning.d/SE-511.json"
  LOG="$ROOT/docs/propuestas/LOG.d/SE-511-IMPLEMENTING.md"
}

@test "la nota de SE-511 no dice que S2 está en curso: S2 está fusionada y AC-3 pendiente" {
  n=$(jq -r .note "$FRAG")
  [[ "$n" != *"S2 en curso"* ]]
  [[ "$n" == *"S2 fusionada (#1515, #1527)"* ]]
  [[ "$n" == *"AC-3"* ]]
}

@test "la nota de SE-511 no conserva el recorte como condicionado a D4 pendiente" {
  n=$(jq -r .note "$FRAG")
  [[ "$n" != *"sigue condicionado a la validación D4"* ]]
}

@test "el límite de WIP no se conserva tras cerrar una excepción sin decisión de la operadora" {
  # Invariante: si la nota declara cerrada la excepción de SE-511 S1, el límite
  # no puede seguir en 6 ocupando su plaza; sin decisión, la nota no la cierra.
  lim=$(jq -r .route.wip_limit.savia_implementing "$STATE")
  note=$(jq -r .route.wip_limit.note "$STATE")
  if [[ "$note" == *"cerrada el 2026-12-03"* ]]; then
    [ "$lim" -lt 6 ]
  fi
}

@test "el LOG de SE-511 no afirma que la excepción de WIP está cerrada" {
  ! grep -q "cerró la excepción de WIP" "$LOG"
}
