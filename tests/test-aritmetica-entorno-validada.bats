#!/usr/bin/env bats
# Un valor de entorno que acaba en aritmética de bash no puede ejecutar órdenes.
# Ref: scripts/lint-aritmetica-sin-uint.sh (docs/rules/domain, lección L1).

setup() {
  REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  MARK="$BATS_TEST_TMPDIR/ejecutado"
  PAYLOAD="x[\$(touch $MARK)]"
}

@test "tool-result-trim: TOOL_RESULT_MAX_CHARS hostil no ejecuta nada y usa 5000" {
  long=$(printf 'a%.0s' $(seq 1 6000))
  run env TOOL_RESULT_MAX_CHARS="$PAYLOAD" bash -c 'printf %s "$1" | bash "$2/scripts/tool-result-trim.sh"' _ "$long" "$REPO"
  [ "$status" -eq 0 ]
  [ ! -e "$MARK" ]
  [[ "$output" == *"truncado a 5000 chars"* ]]
}

@test "tool-result-trim: un límite entero se sigue respetando" {
  run env TOOL_RESULT_MAX_CHARS=10 bash -c 'printf %s abcdefghijklmnopqrstuvwxyz | bash "$1/scripts/tool-result-trim.sh"' _ "$REPO"
  [ "$status" -eq 0 ]
  [[ "$output" == *"truncado a 10 chars"* ]]
}

@test "check-daemon-auth: SAVIA_STALE_THRESHOLD_SECONDS hostil no ejecuta nada" {
  # pid vivo: sin él el estado es stale y el umbral no llega a la aritmética.
  printf '{"status":"running","pid":%d,"ts":"%s"}\n' "$$" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$BATS_TEST_TMPDIR/account1-status.json"
  cp "$BATS_TEST_TMPDIR/account1-status.json" "$BATS_TEST_TMPDIR/account2-status.json"
  run env SAVIA_DAEMON_STATUS_DIR="$BATS_TEST_TMPDIR" SAVIA_STALE_THRESHOLD_SECONDS="$PAYLOAD" \
    bash "$REPO/scripts/check-daemon-auth.sh"
  [ ! -e "$MARK" ]
  [ "$status" -eq 0 ]
}

@test "check-daemon-auth: un subíndice sobre un array ya definido tampoco ejecuta nada" {
  # Con `set -u`, `x[...]` aborta antes de ejecutar; un array existente no.
  printf '{"status":"running","pid":%d,"ts":"%s"}\n' "$$" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" > "$BATS_TEST_TMPDIR/account1-status.json"
  cp "$BATS_TEST_TMPDIR/account1-status.json" "$BATS_TEST_TMPDIR/account2-status.json"
  run env SAVIA_DAEMON_STATUS_DIR="$BATS_TEST_TMPDIR" SAVIA_STALE_THRESHOLD_SECONDS="BASH_VERSINFO[\$(touch $MARK)]" \
    bash "$REPO/scripts/check-daemon-auth.sh"
  [ ! -e "$MARK" ]
  [ "$status" -eq 0 ]
}
