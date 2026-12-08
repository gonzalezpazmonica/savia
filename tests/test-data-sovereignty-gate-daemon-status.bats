#!/usr/bin/env bats
# P1-1 de la revisión de seguridad de la PR #1672: el hook de Claude Code
# trataba cualquier respuesta del daemon sin "BLOCK" (403 sin token, 500,
# JSON con error) como ALLOW. Con un daemon que rechaza, la protección era
# peor que sin daemon. Solo un veredicto ALLOW/BLOCK válido decide; todo lo
# demás cae al fallback regex.

HOOK=".claude/hooks/data-sovereignty-gate.sh"
MOCK="tests/fixtures/shield-mock-daemon.py"
# Cadena de conexión con contraseña: el fallback regex la bloquea.
CONN_INPUT='{"tool_name":"Write","tool_input":{"file_path":"docs/nota.md","content":"url = jdbc:postgresql://db.example.invalid:5432/app?user=app&password=Sup3rS3creta"}}'

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  export TMPDIR="${BATS_TEST_TMPDIR:-/tmp}"
  export CLAUDE_PROJECT_DIR="$TMPDIR/workspace"
  export HOME="$TMPDIR/home"
  mkdir -p "$CLAUDE_PROJECT_DIR/output" "$HOME/.savia"
  printf 'tok-de-prueba\n' > "$HOME/.savia/shield-token"
  export SAVIA_HOOK_PROFILE=security
  unset SAVIA_SHIELD_ENABLED
  MOCK_PID=""
}

teardown() {
  [[ -n "$MOCK_PID" ]] && kill "$MOCK_PID" 2>/dev/null
  wait "$MOCK_PID" 2>/dev/null || true
  cd /
}

start_mock() {
  local status="$1" body="$2" pf="$TMPDIR/mock.port"
  python3 -I "$MOCK" "$pf" "$status" "$body" &
  MOCK_PID=$!
  local i
  for i in $(seq 1 50); do
    [[ -s "$pf" ]] && break
    sleep 0.1
  done
  [[ -s "$pf" ]] || return 1
  export SAVIA_SHIELD_PORT="$(cat "$pf")"
  curl -sf --max-time 2 "http://127.0.0.1:$SAVIA_SHIELD_PORT/health" >/dev/null
}

@test "control: sin daemon, la cadena de conexión se bloquea por fallback" {
  export SAVIA_SHIELD_PORT=1
  run bash "$HOOK" <<< "$CONN_INPUT"
  [ "$status" -eq 2 ]
  [[ "$output" == *connection_string* ]]
}

@test "daemon responde 403 (token ausente o distinto): cae al fallback y bloquea" {
  start_mock 403 '{"error":"unauthorized"}'
  run bash "$HOOK" <<< "$CONN_INPUT"
  [ "$status" -eq 2 ]
  [[ "$output" == *connection_string* ]]
}

@test "daemon responde 500: cae al fallback y bloquea" {
  start_mock 500 '{"error":"boom"}'
  run bash "$HOOK" <<< "$CONN_INPUT"
  [ "$status" -eq 2 ]
  [[ "$output" == *connection_string* ]]
}

@test "daemon responde 200 con JSON sin veredicto: cae al fallback y bloquea" {
  start_mock 200 '{"error":"not found"}'
  run bash "$HOOK" <<< "$CONN_INPUT"
  [ "$status" -eq 2 ]
  [[ "$output" == *connection_string* ]]
}

@test "daemon responde 200 con cuerpo no JSON: cae al fallback y bloquea" {
  start_mock 200 'esto no es json'
  run bash "$HOOK" <<< "$CONN_INPUT"
  [ "$status" -eq 2 ]
  [[ "$output" == *connection_string* ]]
}

@test "daemon con veredicto ALLOW válido y contenido limpio corto: el hook deja pasar (exit 0)" {
  start_mock 200 '{"verdict":"ALLOW","entities":[]}'
  run bash "$HOOK" <<< '{"tool_name":"Write","tool_input":{"file_path":"docs/nota.md","content":"Texto de prueba."}}'
  [ "$status" -eq 0 ]
}

@test "daemon con veredicto ALLOW no es un pase libre: el clasificador local sigue aplicándose y falla cerrado sin él" {
  # El daemon no se autentica (P1 fusion8): su ALLOW nunca omite el clasificador local.
  start_mock 200 '{"verdict":"ALLOW","entities":[]}'
  run bash "$HOOK" <<< '{"tool_name":"Write","tool_input":{"file_path":"docs/nota.md","content":"Texto de prueba sin datos sensibles, de longitud suficiente para pasar por el clasificador."}}'
  [ "$status" -eq 2 ]
  [[ "$output" == *classifier_unavailable* ]]
}

@test "daemon con veredicto ALLOW no exime de las regex de secretos (la cadena de conexión sigue bloqueando)" {
  start_mock 200 '{"verdict":"ALLOW","entities":[]}'
  run bash "$HOOK" <<< "$CONN_INPUT"
  [ "$status" -eq 2 ]
  [[ "$output" == *connection_string* ]]
}

@test "daemon con veredicto BLOCK válido: el hook bloquea por la vía del daemon" {
  start_mock 200 '{"verdict":"BLOCK","entities":[{"type":"CREDENTIAL","text":"x"}]}'
  run bash "$HOOK" <<< "$CONN_INPUT"
  [ "$status" -eq 2 ]
  [[ "$output" == *"BLOQUEADO [Savia Shield]: PII"* ]]
}
