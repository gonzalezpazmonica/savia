#!/usr/bin/env bats

# Cross-provider regression cases for scripts/always-on-runner.sh.
# Each test gets a copied runner and private detector/state directories.
# Ref: SE-279

SCRIPT="scripts/always-on-runner.sh"

setup() {
  set -uo pipefail
  # Carpeta por caso de bats (la borra bats): no depende de que haya TMPDIR.
  TEST_ROOT="${BATS_TEST_TMPDIR:?}"
  export HOME="$TEST_ROOT/home"
  unset ALWAYS_ON_COOLDOWN_MINUTES
  RUNNER="$TEST_ROOT/scripts/always-on-runner.sh"
  DETECTORS="$TEST_ROOT/scripts/always-on/detectors"
  REPORTERS="$TEST_ROOT/scripts/always-on/reporters"
  PROJECT="$TEST_ROOT/project"
  mkdir -p "$DETECTORS" "$REPORTERS" "$PROJECT" "$HOME"
  cp "$BATS_TEST_DIRNAME/../$SCRIPT" "$RUNNER"
  chmod +x "$RUNNER"
}

write_detector() {
  cat > "$DETECTORS/probe.sh"
  chmod +x "$DETECTORS/probe.sh"
}

state_file() {
  printf '%s/output/always-on/state/probe-state.json' "$PROJECT"
}

set_state() {
  mkdir -p "$PROJECT/output/always-on/state"
  printf '%s\n' "$1" > "$(state_file)"
}

@test "un detector no cero con JSON incrementa fallos, preserva el codigo y no los reinicia" {
  write_detector <<'DETECTOR'
printf '{"triggered":false}\n'
exit 7
DETECTOR
  set_state '{"last_run":null,"last_alert":null,"consecutive_failures":2,"disabled":false}'

  run env PROJECT_ROOT="$PROJECT" "$RUNNER" probe --once --detect-only

  [ "$status" -ne 0 ]
  [ "$(jq -r '.status' <<<"$output")" = error ]
  [ "$(jq -r '.consecutive_failures' "$(state_file)")" = 3 ]
  [ "$(jq -r '.disabled' "$(state_file)")" = true ]
}

@test "un detector no cero sin salida incrementa fallos y devuelve error no cero" {
  write_detector <<'DETECTOR'
exit 9
DETECTOR

  run env PROJECT_ROOT="$PROJECT" "$RUNNER" probe --once --detect-only

  [ "$status" -ne 0 ]
  [ "$(jq -r '.status' <<<"$output")" = error ]
  [ "$(jq -r '.consecutive_failures' "$(state_file)")" = 1 ]
}

@test "salida vacia de detector sano no se registra como clear" {
  write_detector <<'DETECTOR'
exit 0
DETECTOR

  run env PROJECT_ROOT="$PROJECT" "$RUNNER" probe --once

  [ "$(jq -r '.status' <<<"$output")" != clear ]
}

@test "JSON invalido de detector sano no se registra como clear" {
  write_detector <<'DETECTOR'
printf 'esto no es JSON\n'
exit 0
DETECTOR

  run env PROJECT_ROOT="$PROJECT" "$RUNNER" probe --once

  [ "$(jq -r '.status' <<<"$output")" != clear ]
}

@test "al alcanzar el maximo queda desactivado y la siguiente ejecucion lo informa" {
  write_detector <<'DETECTOR'
printf '{"error":"fallo","triggered":false}\n'
exit 0
DETECTOR
  set_state '{"last_run":null,"last_alert":null,"consecutive_failures":2,"disabled":false}'

  run env PROJECT_ROOT="$PROJECT" "$RUNNER" probe --once
  [ "$(jq -r '.disabled' "$(state_file)")" = true ]

  run env PROJECT_ROOT="$PROJECT" "$RUNNER" probe
  [ "$status" -eq 0 ]
  [ "$(jq -r '.status' <<<"$output")" = disabled ]
  [[ "$output" == *"max consecutive failures reached"* ]]
}

@test "un detector sano reinicia fallos en clear, cooldown y alert" {
  write_detector <<'DETECTOR'
printf '%s\n' "$DETECTOR_JSON"
exit 0
DETECTOR
  mkdir -p "$REPORTERS"
  cat > "$REPORTERS/generic-alert.sh" <<'REPORTER'
while [[ $# -gt 0 ]]; do
  if [[ "$1" == --output ]]; then shift; : > "$1"; fi
  shift
done
REPORTER

  set_state '{"last_run":null,"last_alert":null,"consecutive_failures":2,"disabled":false}'
  run env PROJECT_ROOT="$PROJECT" DETECTOR_JSON='{"triggered":false}' "$RUNNER" probe
  [ "$(jq -r '.status' <<<"$output")" = clear ]
  [ "$(jq -r '.consecutive_failures' "$(state_file)")" = 0 ]

  set_state '{"last_run":null,"last_alert":"2099-01-01T00:00:00Z","consecutive_failures":2,"disabled":false}'
  run env PROJECT_ROOT="$PROJECT" DETECTOR_JSON='{"triggered":true}' "$RUNNER" probe
  [ "$(jq -r '.status' <<<"$output")" = cooldown ]
  [ "$(jq -r '.consecutive_failures' "$(state_file)")" = 0 ]

  set_state '{"last_run":null,"last_alert":null,"consecutive_failures":2,"disabled":false}'
  run env PROJECT_ROOT="$PROJECT" DETECTOR_JSON='{"triggered":true}' "$RUNNER" probe
  [ "$(jq -r '.status' <<<"$output")" = alert ]
  [ "$(jq -r '.consecutive_failures' "$(state_file)")" = 0 ]
}

@test "boundary: el segundo fallo de tres no desactiva el detector" {
  write_detector <<'DETECTOR'
exit 9
DETECTOR
  set_state '{"last_run":null,"last_alert":null,"consecutive_failures":1,"disabled":false}'

  run env PROJECT_ROOT="$PROJECT" "$RUNNER" probe

  [ "$status" -eq 9 ]
  [ "$(jq -r '.consecutive_failures' "$(state_file)")" -eq 2 ]
  [ "$(jq -r '.disabled' "$(state_file)")" = false ]
}

@test "zero minutos de enfriamiento no silencia una alerta recien emitida" {
  write_detector <<'DETECTOR'
printf '{"triggered":true}\n'
DETECTOR
  set_state "{\"last_run\":null,\"last_alert\":\"$(date -u +%Y-%m-%dT%H:%M:%SZ)\",\"consecutive_failures\":0,\"disabled\":false}"

  run env PROJECT_ROOT="$PROJECT" ALWAYS_ON_COOLDOWN_MINUTES=0 "$RUNNER" probe

  [ "$status" -eq 0 ]
  [[ "$output" == *'"status":"alert"'* ]]
}

@test "nonexistent: un detector que no existe sale con error y no crea estado" {
  run env PROJECT_ROOT="$PROJECT" "$RUNNER" probe --once

  [ "$status" -ne 0 ]
  [[ "$output" == *"Detector not found"* ]]
  [ ! -e "$(state_file)" ]
}
