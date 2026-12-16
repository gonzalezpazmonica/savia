#!/usr/bin/env bats
setup() {
  ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME/.savia/focal-state"
}
@test "rechaza traversal del nido" {
  run env SAVIA_NIDO=../../escape bash "$ROOT/scripts/focal-switch.sh" --save-only
  [ "$status" -ne 0 ]
  [ ! -e "$HOME/escape.json" ]
}
@test "rechaza enlace de estado fuera del directorio" {
  echo sentinel > "$HOME/target"
  ln -s "$HOME/target" "$HOME/.savia/focal-state/nido.json"
  run bash "$ROOT/scripts/focal-switch.sh" --save-only --nido nido
  [ "$status" -ne 0 ]
  [ "$(cat "$HOME/target")" = sentinel ]
}
@test "acepta nido sencillo" {
  run bash "$ROOT/scripts/focal-switch.sh" --save-only --nido nido-1
  [ "$status" -eq 0 ]
  [ -f "$HOME/.savia/focal-state/nido-1.json" ]
}
