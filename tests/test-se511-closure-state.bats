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

# Invariante derivado del estado: si la nota de SE-511 o el LOG declaran S1
# cerrada, la nota de route no conserva «5.º hueco solo para SE-511 S1» salvo
# que cite una excepción vigente para S2 («5.º hueco solo para SE-511 S2»).
wip_coherente() {  # $1=nota SE-511  $2=texto LOG  $3=nota route
  local cerrada=0
  [[ "$1" == *"S1 cerrada"* || "$2" == *"Liberar S1"* ]] && cerrada=1
  [ "$cerrada" -eq 0 ] && return 0
  if [[ "$3" == *"5.º hueco solo para SE-511 S1"* ]]; then
    [[ "$3" == *"5.º hueco solo para SE-511 S2"* ]] || return 1
  fi
  return 0
}

@test "la nota de route no conserva la plaza de SE-511 S1 tras declararla cerrada sin excepción para S2" {
  run wip_coherente "$(jq -r .note "$FRAG")" "$(cat "$LOG")" "$(jq -r .route.wip_limit.note "$STATE")"
  [ "$status" -eq 0 ]
}

@test "caso negativo: S1 cerrada con la nota de route antigua se detecta como incoherente" {
  run wip_coherente "S1 cerrada el 2026-12-03" "" "5.º hueco solo para SE-511 S1; vuelve a 4 al cerrar S1"
  [ "$status" -eq 1 ]
}

@test "caso positivo: S1 cerrada con excepción citada para S2 es coherente" {
  run wip_coherente "S1 cerrada el 2026-12-03" "" "5.º hueco solo para SE-511 S1 (cerrada) · 5.º hueco solo para SE-511 S2; vuelve a 4 al cerrar S2 (AC-3)"
  [ "$status" -eq 0 ]
}

@test "el LOG de SE-511 no dice que la excepción queda sin cerrar y cita la decisión sobre S2" {
  ! grep -q "no se da por cerrada" "$LOG"
  grep -q "Excepción para SE-511 S2" "$LOG"
}

@test "la nota de route cita la decisión de la operadora para SE-511 S2 y mantiene el límite en 6" {
  note=$(jq -r .route.wip_limit.note "$STATE")
  [[ "$note" == *"«Excepción para SE-511 S2»"* ]]
  [[ "$note" == *"5.º hueco solo para SE-511 S2"* ]]
  [ "$(jq -r .route.wip_limit.savia_implementing "$STATE")" -eq 6 ]
}
