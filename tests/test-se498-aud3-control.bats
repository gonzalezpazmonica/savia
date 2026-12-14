#!/usr/bin/env bats
# SE-498 — auditoría externa 2026-12-14 sobre savia-control.py.
#
# P1 nº 3: una instantánea válida pero anterior de state.json conservaba el número de
#          revocación (por diario y marca) y perdía el modo revocado.
# P2:      un acuse anterior (misma época y modo) ocultaba el fallo de una parada renovada.

load fixtures/savia-control/setup

setup() { setup_control; }

@test "P1-3: state.json de una instantánea válida anterior: el plano deniega (STALE_STATE)" {
  sc pause --scope executor:a --reason uno
  cp "$SAVIA_CONTROL_DIR/state.json" "$T/old-state.json"
  run sc revoke --reason dos
  [ "$status" -eq 0 ]
  cp "$T/old-state.json" "$SAVIA_CONTROL_DIR/state.json"
  run sc check --executor b
  echo "$output"
  [ "$status" -eq 6 ]
  [[ "$output" == *REVOKED* ]]
  [[ "$output" == *STALE_STATE* ]]
}

@test "P1-3: la recuperación desde STALE_STATE parte de un stop_seq mayor y deja la instantánea aparte" {
  sc pause --scope executor:a --reason uno
  cp "$SAVIA_CONTROL_DIR/state.json" "$T/old-state.json"
  sc revoke --reason dos
  cp "$T/old-state.json" "$SAVIA_CONTROL_DIR/state.json"
  run sc pause --scope executor:c --reason tres
  [ "$status" -eq 0 ]
  run sc check --executor b
  [ "$status" -eq 6 ]
  [[ "$output" == *REVOKED* ]]
  grep -q '"op":"STALE_STATE"' "$SAVIA_CONTROL_DIR/control.jsonl"
  ls "$SAVIA_CONTROL_DIR" | grep -q 'state.json.stale-'
}

@test "P1-3 negativo: un estado coherente con el diario no es STALE_STATE" {
  sc pause --scope executor:a --reason uno
  sc revoke --reason dos
  run sc status
  [[ "$output" != *STALE_STATE* ]]
  run sc check --executor b
  [[ "$output" != *STALE_STATE* ]]
}

@test "P2: un acuse anterior con la misma época y modo no oculta el fallo de la parada renovada" {
  register a
  run sc pause --reason uno
  [ "$status" -eq 0 ]
  run sc status
  [ "$status" -eq 0 ]
  # El adaptador deja de responder; llega una parada renovada (misma época, mismo modo).
  printf '#!/usr/bin/env bash\nif [ "$1" = halt ]; then exit 1; fi\necho "{\\"native_state\\":\\"STOPPED\\",\\"pending_manual\\":null}"\n' > "$T/adapters/a"
  run sc pause --reason dos
  echo "$output"
  [[ "$output" == *SIN_ACUSE* ]]
  run sc status
  echo "$output"
  [ "$status" -eq 3 ]
  [[ "$output" == *"PROPAGATION_INCOMPLETE a"* ]]
}

@test "P2 negativo: con acuse de la última orden, status sale 0" {
  register a
  sc pause --reason uno
  sc pause --reason dos
  run sc status
  echo "$output"
  [ "$status" -eq 0 ]
}
