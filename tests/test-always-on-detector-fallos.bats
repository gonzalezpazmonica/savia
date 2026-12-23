#!/usr/bin/env bats
# scripts/always-on-runner.sh: un detector que falla nunca cuenta como pasada
# limpia. Se conserva su código de salida, no se ponen los fallos a cero y una
# salida vacía o que no es un objeto JSON es error aunque salga con 0.
# Detectores falsos, estado y HOME en un directorio temporal.
# Ref: SE-279

SCRIPT="scripts/always-on-runner.sh"

setup() {
  set -uo pipefail
  REPO="$BATS_TEST_DIRNAME/.."
  TMP="$(mktemp -d "${BATS_TMPDIR:?}/detector-XXXXXX")"
  export HOME="$TMP/home" PROJECT_ROOT="$TMP/root"
  unset ALWAYS_ON_COOLDOWN_MINUTES
  mkdir -p "$HOME" "$TMP/scripts/always-on/detectors" "$PROJECT_ROOT/output/always-on/state"
  cp "$REPO/scripts/always-on-runner.sh" "$TMP/scripts/"
  STATE="$PROJECT_ROOT/output/always-on/state/fake-state.json"
}

teardown() {
  [[ -n "${TMP:-}" && -d "$TMP" ]] && rm -rf -- "$TMP"
}

# $1 = salida del detector (literal), $2 = código de salida.
detector() {
  printf '#!/usr/bin/env bash\nprintf %%s %q\nexit %d\n' "$1" "$2" \
    > "$TMP/scripts/always-on/detectors/fake.sh"
}

prior_failures() {
  printf '{"last_run":null,"last_alert":null,"consecutive_failures":%d,"disabled":false}\n' "$1" > "$STATE"
}

runner() {
  run bash "$TMP/scripts/always-on-runner.sh" fake "$@"
  echo "status=$status output=$output state=$(cat "$STATE" 2>/dev/null)"
}

# $1 = código de salida esperado, $2 = fallos acumulados esperados.
assert_error() {
  [ "$status" -eq "$1" ]
  [[ "$output" == *'"status":"error"'* ]]
  [ "$(jq -r .status <<<"$output")" = "error" ]
  [ "$(jq -r .failures <<<"$output")" = "$2" ]
  [ "$(jq -r .consecutive_failures "$STATE")" = "$2" ]
}

# ── detector que falla ──────────────────────────────────────────────────────

@test "falla sin salida: conserva el código y suma un fallo" {
  detector '' 7
  prior_failures 1
  runner
  assert_error 7 2
}

@test "falla tras escribir JSON limpio: no es clear" {
  detector '{"triggered":false}' 3
  prior_failures 1
  runner
  assert_error 3 2
}

@test "falla tras escribir JSON con triggered: no genera alerta" {
  detector '{"triggered":true}' 4
  runner --once
  assert_error 4 1
  [ -z "$(compgen -G "$PROJECT_ROOT/output/always-on/*.md")" ]
}

@test "falla tras escribir texto a medias: no es clear" {
  detector '{"triggered":' 5
  runner
  assert_error 5 1
}

@test "JSON con error y salida 0: sale con código distinto de 0" {
  detector '{"error":"boom"}' 0
  runner
  assert_error 1 1
}

# ── salida inservible con código 0 ──────────────────────────────────────────

@test "salida vacía con 0: error" {
  detector '' 0
  prior_failures 1
  runner
  assert_error 1 2
}

@test "texto que no es JSON con 0: error" {
  detector 'todo bien' 0
  prior_failures 1
  runner
  assert_error 1 2
}

@test "dos objetos JSON pegados con 0: error" {
  detector '{"triggered":false}{"triggered":false}' 0
  runner
  assert_error 1 1
}

@test "JSON que no es un objeto: error" {
  detector '[]' 0
  runner
  assert_error 1 1
}

@test "tercer fallo sin salida útil desactiva el detector" {
  detector 'ruido' 2
  prior_failures 2
  runner
  assert_error 2 3
  [ "$(jq -r .disabled "$STATE")" = "true" ]
  runner
  [ "$status" -eq 0 ]
  [ "$(jq -r .status <<<"$output")" = "disabled" ]
}

# ── casos límite ────────────────────────────────────────────────────────────

@test "detector cortado por timeout: conserva el 124 y suma un fallo" {
  printf '#!/usr/bin/env bash\ntimeout 0.1 sleep 5\n' > "$TMP/scripts/always-on/detectors/fake.sh"
  prior_failures 1
  runner
  assert_error 124 2
}

@test "JSON null con salida 0: error" {
  detector 'null' 0
  runner
  assert_error 1 1
}

@test "fichero de estado vacío (empty): el fallo cuenta como el primero" {
  detector '' 0
  : > "$STATE"
  runner
  assert_error 1 1
}

# ── detector sano: sin cambios ──────────────────────────────────────────────

@test "sano sin hallazgos: clear, sale con 0 y pone los fallos a cero" {
  detector '{"triggered":false,"reason":"nada"}' 0
  prior_failures 2
  runner
  [ "$status" -eq 0 ]
  [ "$(jq -r .status <<<"$output")" = "clear" ]
  [ "$(jq -r .consecutive_failures "$STATE")" = "0" ]
}

@test "sano con hallazgos: alert y después cooldown" {
  detector '{"triggered":true}' 0
  runner
  [ "$status" -eq 0 ]
  [ "$(jq -r .status <<<"$output")" = "alert" ]
  runner
  [ "$status" -eq 0 ]
  [ "$(jq -r .status <<<"$output")" = "cooldown" ]
}

@test "sano con hallazgos y --detect-only: devuelve la salida del detector" {
  detector '{"triggered":true,"count":2}' 0
  runner --detect-only
  [ "$status" -eq 0 ]
  run bash "$TMP/scripts/always-on-runner.sh" fake --detect-only
  [ "$output" = '{"triggered":true,"count":2}' ]
}

# ── enfriamiento ────────────────────────────────────────────────────────────

@test "un fallo conserva last_alert: la pasada siguiente sigue en cooldown" {
  detector '{"triggered":true}' 0
  runner
  [[ "$output" == *'"status":"alert"'* ]]
  alerted="$(jq -r .last_alert "$STATE")"
  detector '' 7
  runner
  assert_error 7 1
  [ "$(jq -r .last_alert "$STATE")" = "$alerted" ]
  detector '{"triggered":true}' 0
  runner
  [ "$status" -eq 0 ]
  [[ "$output" == *'"status":"cooldown"'* ]]
}

# ── detector memory-consolidation ───────────────────────────────────────────

@test "memory-consolidation con dos fechas: usa la más reciente y da JSON válido" {
  mkdir -p "$PROJECT_ROOT/scripts" "$HOME/.savia-memory/auto"
  printf '#!/usr/bin/env bash\necho "total: 3"\n' > "$PROJECT_ROOT/scripts/memory-store.sh"
  today="$(date +%F)"
  printf 'Última consolidación: %s\nÚltima consolidación: 2020-01-01\n' "$today" \
    > "$HOME/.savia-memory/auto/MEMORY.md"
  cp "$REPO/scripts/always-on/detectors/memory-consolidation.sh" "$TMP/scripts/always-on/detectors/fake.sh"
  runner
  [ "$status" -eq 0 ]
  [[ "$output" == *'"status":"clear"'* ]]
  [ "$(jq -r .consecutive_failures "$STATE")" = "0" ]
}
