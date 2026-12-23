#!/usr/bin/env bats
# Ref: CLAUDE.md Rule #1 · .claude/hooks/block-pat-file-write.sh, lectura sin jq ni python3.
# Sin ninguna de las dos herramientas el guard no puede interpretar el JSON: toda entrada que no sea un
# objeto con una única ruta literal bloquea. La entrada vacía pasa: no hay ninguna escritura que evaluar.

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
HOOK="$ROOT/.claude/hooks/block-pat-file-write.sh"

setup() {
  export TMPDIR="$BATS_TEST_TMPDIR"
  WS="$BATS_TEST_TMPDIR/ws"
  BIN="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$WS/scripts" "$BIN"
  local t
  for t in bash cat grep sed tr timeout realpath dirname basename head cut git env mktemp rm; do
    ln -sf "$(command -v "$t")" "$BIN/$t"
  done
  export SAVIA_TRUSTED_BIN_DIRS="$BIN" CLAUDE_PROJECT_DIR="$WS"
  unset SAVIA_PAT_BLOCK
}

guard() { bash "$HOOK" < "$BATS_TEST_TMPDIR/in"; }

@test "el entorno de la prueba no tiene jq ni python3" {
  [ ! -e "$BIN/jq" ]
  [ ! -e "$BIN/python3" ]
  printf '{"tool_input":{"file_path":"%s/scripts/a.sh","content":"mi token"}}' "$WS" > "$BATS_TEST_TMPDIR/in"
  run guard
  [ "$status" -eq 2 ]
  [[ "$output" == *"jq no disponible"* ]]
}

@test "sin jq ni python3: cada entrada ilegible bloquea" {
  local entrada fallos=""
  for entrada in 'esto no es json' '{' '{"tool_input":' '[]' '{}' '   ' 'null' \
    '{"tool_input":{"content":"hola"}}' '{"tool_input":{"file_path":}}' \
    '{"tool_input":{"file_path":"a.sh"}' '{"tool_input":{"file_path":"a.sh","path":"b.sh"}}'; do
    printf '%s' "$entrada" > "$BATS_TEST_TMPDIR/in"
    run guard
    [[ "$status" -eq 2 && "$output" == *"no se puede evaluar"* ]] || fallos="$fallos <$entrada>($status)"
  done
  echo "fallos:$fallos"
  [ -z "$fallos" ]
}

@test "sin jq ni python3: la entrada vacía pasa, no hay nada que evaluar" {
  : > "$BATS_TEST_TMPDIR/in"
  run guard
  [ "$status" -eq 0 ]
}

@test "sin jq ni python3: una ruta literal simple sin credencial pasa" {
  printf '{"tool_input":{"file_path":"%s/scripts/a.sh","content":"echo hola"}}' "$WS" > "$BATS_TEST_TMPDIR/in"
  run guard
  [ "$status" -eq 0 ]
}
