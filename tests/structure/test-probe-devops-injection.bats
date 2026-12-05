#!/usr/bin/env bats
# Ref: barrido de interpolación 2026-11-27 — scripts/probe-devops.sh
# El script hacía eval de asignaciones generadas con json.dumps (comillas
# dobles): un valor "$(orden)" en el JSON de config se ejecutaba.

setup() {
  ROOT_DIR="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
  SCRIPT="$ROOT_DIR/scripts/probe-devops.sh"
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.azure"
}

@test "probe-devops: script exists and uses strict mode" {
  [ -f "$SCRIPT" ]
  grep -q 'set -euo pipefail' "$SCRIPT"
}

@test "seguridad: \$() en org del JSON no se ejecuta" {
  local s="$BATS_TEST_TMPDIR/PWNED"
  printf '{"pat_file":"nope","org":"$(touch %s)","project":"`touch %s2`"}' "$s" "$s" > "$BATS_TEST_TMPDIR/c.json"
  run bash "$SCRIPT" "$BATS_TEST_TMPDIR/c.json"
  [ ! -e "$s" ]
  [ ! -e "${s}2" ]
}

@test "seguridad: pat_file con \$() no se ejecuta y se informa PAT ausente" {
  local s="$BATS_TEST_TMPDIR/PWNED3"
  printf '{"pat_file":"$(touch %s)","org":"o","project":"p"}' "$s" > "$BATS_TEST_TMPDIR/c.json"
  run bash "$SCRIPT" "$BATS_TEST_TMPDIR/c.json"
  [ "$status" -eq 2 ]
  [[ "$output" == *"PAT file not found"* ]]
  [ ! -e "$s" ]
}
