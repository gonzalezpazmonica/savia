#!/usr/bin/env bats
# AUD14: law-check.sh no puede dar PASS con un índice vacío o ilegible.

setup() {
  REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  T="$(mktemp -d)"
  mkdir -p "$T/scripts" "$T/laws"
  cp "$REPO_ROOT/scripts/law-check.sh" "$T/scripts/"
}

@test "índice vacío: falla (no PASS 0 leyes)" {
  : > "$T/laws/index.yaml"
  run bash "$T/scripts/law-check.sh"
  [ "$status" -ne 0 ]
  [[ "$output" != *"PASS"* ]]
}

@test "índice ausente: falla" {
  run bash "$T/scripts/law-check.sh"
  [ "$status" -ne 0 ]
  [[ "$output" != *"PASS"* ]]
}

@test "índice sin ninguna ley: falla" {
  printf 'laws:\n' > "$T/laws/index.yaml"
  run bash "$T/scripts/law-check.sh"
  [ "$status" -ne 0 ]
}

@test "registry real: sigue pasando" {
  run bash "$REPO_ROOT/scripts/law-check.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == PASS* ]]
}
