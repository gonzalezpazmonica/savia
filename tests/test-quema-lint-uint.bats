#!/usr/bin/env bats
# Los datos externos que entran en aritmética de bash pasan por scripts/lib/uint.sh.

ROOT="$BATS_TEST_DIRNAME/.."

setup() {
  TMP="$(mktemp -d)"
  MARK="$TMP/ejecutado"
  PAYLOAD="HOME[\$(touch $MARK)]"
}
teardown() { rm -rf "$TMP"; }

# ci-bats-sombra-grupo.sh y subagent-scope-guard-check.sh son de gobernanza: su
# arreglo va en un parche aparte, que endurece este caso a cero hallazgos.
@test "el lint de aritmética solo señala los dos ficheros de gobernanza pendientes" {
  run bash "$ROOT/scripts/lint-aritmetica-sin-uint.sh"
  [[ "$output" == *"ANALIZADOS:"* ]]
  otros="$(grep -E '^[^ :]+:[0-9]+:' <<<"$output" \
    | grep -vE '^scripts/(ci-bats-sombra-grupo|subagent-scope-guard-check)\.sh:' || true)"
  [ -z "$otros" ]
}

@test "tool-result-trim: un tope hostil no se ejecuta y la salida pasa" {
  run env TOOL_RESULT_MAX_CHARS="$PAYLOAD" bash "$ROOT/scripts/tool-result-trim.sh" <<<"hola"
  [ "$status" -eq 0 ]
  [ ! -e "$MARK" ]
  [[ "$output" == *"hola"* ]]
}

@test "check-daemon-auth: un umbral hostil falla cerrado sin ejecutarse" {
  printf '{"status":"running","ts":"%s"}\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >"$TMP/account1-status.json"
  cp "$TMP/account1-status.json" "$TMP/account2-status.json"
  run env SAVIA_DAEMON_STATUS_DIR="$TMP" SAVIA_STALE_THRESHOLD_SECONDS="$PAYLOAD" \
    bash "$ROOT/scripts/check-daemon-auth.sh"
  [ "$status" -eq 2 ]
  [ ! -e "$MARK" ]
}

@test "eval-suite-verdict: un contador Failed ilegible en aritmética es FAIL" {
  run bash "$ROOT/scripts/eval-suite-verdict.sh" 0 <<<$'Passed: 3\nFailed: 08'
  [ "$status" -eq 1 ]
  [[ "$output" == *"FAIL"* ]]
}

@test "slm-data-prep format: rechaza un stride con cero inicial" {
  run bash "$ROOT/scripts/slm-data-prep.sh" format --project p --chunk-size 4096 --stride 010
  [ "$status" -ne 0 ]
  [[ "$output" == *"stride"*"without leading zeros"* ]]
}
