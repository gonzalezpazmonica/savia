#!/usr/bin/env bats
setup() {
  ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
}
@test "save no declara éxito si no puede crear el directorio" {
  touch "$HOME/file"
  run env CONTEXT_CACHE_DIR="$HOME/file/cache" bash "$ROOT/scripts/context-snapshot.sh" save
  [ "$status" -ne 0 ]
  [[ "$output" != *"Snapshot saved"* ]]
}
@test "save informa éxito cuando se guarda" {
  run env CONTEXT_CACHE_DIR="$HOME/cache" bash "$ROOT/scripts/context-snapshot.sh" save
  [ "$status" -eq 0 ]
  [[ "$output" == *"Snapshot saved"* ]]
  [ -f "$HOME/cache/last-session.json" ]
}
