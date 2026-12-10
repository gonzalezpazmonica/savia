#!/usr/bin/env bats
# SE-498 F1 — adaptador del merge-sprint (S1) para el plano de control (R4).
#
# pause → `merge-sprint.sh stop`; revoke → `stop` + `revoke` (mueve el grant);
# resume no levanta nada: el STOP de S1 solo lo levanta un grant nuevo de la operadora,
# así que el acuse es STOPPED con pending_manual. status lee el fichero STOP.
# Todo con MERGE_SPRINT_HOME temporal; merge-sprint.sh no se modifica.

load fixtures/savia-control/setup

setup() {
  setup_control
  cp "$SRC_ROOT/scripts/merge-sprint.sh" "$SRC_ROOT/scripts/derived.sh" "$R/scripts/"
  mkdir -p "$R/scripts/lib"; cp "$SRC_ROOT/scripts/lib/path-contain.sh" "$SRC_ROOT/scripts/lib/safe_rmtree.py" "$R/scripts/lib/"
  mkdir -p "$R/scripts/control-adapters" "$MERGE_SPRINT_HOME"
  if [[ -f "$SRC_ROOT/scripts/control-adapters/merge-sprint.sh" ]]; then
    cp "$SRC_ROOT/scripts/control-adapters/merge-sprint.sh" "$R/scripts/control-adapters/"
  fi
  ADP="$R/scripts/control-adapters/merge-sprint.sh"
  echo '{"digest":"d","id":"g1","issued_at":"x","expires_epoch":9999999999,"max_merges":1,"merged":0}' > "$MERGE_SPRINT_HOME/grant.json"
}

native() { jget <(printf '%s' "$1") 'd["native_state"]'; }

register_ms() {
  mkdir -p "$SAVIA_CONTROL_DIR"
  printf '{"merge-sprint":{"adapter":"%s"}}' "$ADP" > "$SAVIA_CONTROL_DIR/executors.json"
}

@test "F1 S1: halt en pausa crea el STOP del sprint y conserva el grant" {
  [ -x "$ADP" ]
  run "$ADP" halt 0 PAUSED "revisar #1500"
  [ "$status" -eq 0 ]; [ "$(native "$output")" = STOPPED ]
  [ -e "$MERGE_SPRINT_HOME/STOP" ]
  [ -f "$MERGE_SPRINT_HOME/grant.json" ]
}

@test "F1 S1: halt en revoke crea el STOP y mueve el grant" {
  run "$ADP" halt 1 REVOKED "revocar"
  [ "$status" -eq 0 ]; [ "$(native "$output")" = STOPPED ]
  [ -e "$MERGE_SPRINT_HOME/STOP" ]
  [ ! -e "$MERGE_SPRINT_HOME/grant.json" ]
  ls "$MERGE_SPRINT_HOME"/grant.revoked.* >/dev/null
}

@test "F1 S1: resume no levanta el STOP nativo y deja la orden manual" {
  "$ADP" halt 0 PAUSED x >/dev/null
  run "$ADP" resume 0
  [ "$status" -eq 0 ]; [ "$(native "$output")" = STOPPED ]
  [ -e "$MERGE_SPRINT_HOME/STOP" ]
  [[ "$(jget <(printf '%s' "$output") 'd["pending_manual"]')" == "merge-sprint.sh grant "* ]]
}

@test "F1 S1: status refleja el fichero STOP; sin STOP, RUNNING" {
  run "$ADP" status; [ "$(native "$output")" = RUNNING ]
  touch "$MERGE_SPRINT_HOME/STOP"
  run "$ADP" status; [ "$(native "$output")" = STOPPED ]
}

@test "F1 S1: argumentos de más o subcomando desconocido salen 2 sin tocar nada" {
  run "$ADP" halt 0 PAUSED; [ "$status" -eq 2 ]
  run "$ADP" resume; [ "$status" -eq 2 ]
  run "$ADP" otra; [ "$status" -eq 2 ]
  [ ! -e "$MERGE_SPRINT_HOME/STOP" ]
  [ -f "$MERGE_SPRINT_HOME/grant.json" ]
}

@test "F1 S1: un motivo que empieza por guion no se toma como opción" {
  run "$ADP" halt 0 PAUSED "--help"
  [ "$status" -eq 0 ]; [ -e "$MERGE_SPRINT_HOME/STOP" ]
}

@test "F1 S1: integrado, revoke propaga al sprint y status sale 0" {
  register_ms
  run sc revoke --reason "para todo"; [ "$status" -eq 0 ]
  [ ! -e "$MERGE_SPRINT_HOME/grant.json" ]
  run sc status; echo "$output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"EXECUTOR merge-sprint esperado=REVOKED nativo=STOPPED"* ]]
}

@test "F1 S1: si merge-sprint.sh falla, no hay acuse y status sale 3 PROPAGATION_INCOMPLETE" {
  register_ms
  chmod -x "$R/scripts/merge-sprint.sh"
  printf '#!/bin/sh\nexit 1\n' > "$R/scripts/merge-sprint.sh"; chmod +x "$R/scripts/merge-sprint.sh"
  run sc pause --reason x
  [[ "$output" == *"SIN_ACUSE merge-sprint"* ]]
  run sc status
  [ "$status" -eq 3 ]; [[ "$output" == *PROPAGATION_INCOMPLETE* ]]
}

@test "AEK P1: revoke sin acuse del ejecutor sale distinto de 0 con REVOKE_SIN_ACUSE y deja la revocación registrada" {
  register_ms
  printf '#!/bin/sh\nexit 1\n' > "$R/scripts/merge-sprint.sh"; chmod +x "$R/scripts/merge-sprint.sh"
  run sc revoke --reason x
  [ "$status" -ne 0 ]
  [[ "$output" == *"SIN_ACUSE merge-sprint"* ]]
  [[ "$output" == *"REVOKE_SIN_ACUSE"* ]]
  [[ "$output" == *"revocación registrada, sin acuse"* ]]
}

@test "AEK P1: revoke con acuse de todos los ejecutores sigue saliendo 0" {
  register_ms
  run sc revoke --reason ok; [ "$status" -eq 0 ]
  [[ "$output" != *REVOKE_SIN_ACUSE* ]]
}
