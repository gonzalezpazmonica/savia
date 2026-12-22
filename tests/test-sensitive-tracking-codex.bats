#!/usr/bin/env bats

# TDD cruzado para la punta 746701e0edf5f943f733f351bce79d90c7bbc7c1.
# No edita el código probado; cada escenario prepara su propio proyecto temporal.

setup() {
  TEST_ROOT="$BATS_TEST_TMPDIR/project"
  mkdir -p "$TEST_ROOT/.claude/hooks" "$TEST_ROOT/.claude/external-memory" \
    "$TEST_ROOT/config" "$TEST_ROOT/private" "$TEST_ROOT/.claude/profiles" \
    "$TEST_ROOT/projects/demo/private"
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  cp "$REPO_ROOT/.claude/hooks/block-sensitive-tracking.sh" \
    "$TEST_ROOT/.claude/hooks/block-sensitive-tracking.sh"
  cp -r "$REPO_ROOT/.claude/hooks/lib" "$TEST_ROOT/.claude/hooks/lib"
  cp "$REPO_ROOT/config/sensitive-paths.yaml" "$TEST_ROOT/config/sensitive-paths.yaml"
  chmod +x "$TEST_ROOT/.claude/hooks/block-sensitive-tracking.sh"
  mkdir -p "$BATS_TEST_TMPDIR/outside/.claude/external-memory/auto"
  ln -s "$BATS_TEST_TMPDIR/outside/.claude/external-memory/auto" \
    "$TEST_ROOT/.claude/external-memory/auto"
  mkdir -p "$TEST_ROOT/linked-protected"
  ln -s "$TEST_ROOT/projects/demo/private" "$TEST_ROOT/linked-protected/alias"
  mkdir -p "$TEST_ROOT/linked-external"
  ln -s "$TEST_ROOT/.claude/external-memory/auto" "$TEST_ROOT/linked-external/alias"
}

run_hook() {
  local path="$1" json
  json=$(jq -nc --arg path "$path" '{tool_name:"Write",tool_input:{file_path:$path}}')
  printf '%s' "$json" | CLAUDE_PROJECT_DIR="$TEST_ROOT" SAVIA_HOOK_PROFILE=security \
    bash "$TEST_ROOT/.claude/hooks/block-sensitive-tracking.sh"
}

@test "bloquea ruta N3 literal" {
  run run_hook '.claude/external-memory/auto/note.md'
  [ "$status" -eq 2 ]
}

@test "bloquea ruta N3 normalizada con ../" {
  run run_hook 'private/../.claude/external-memory/auto/note.md'
  [ "$status" -eq 2 ]
}

@test "bloquea ruta N3 absoluta" {
  run run_hook "$TEST_ROOT/.claude/external-memory/auto/note.md"
  [ "$status" -eq 2 ]
}

@test "bloquea enlace del proyecto que resuelve fuera hacia N3" {
  run run_hook 'linked-external/alias/note.md'
  [ "$status" -eq 2 ]
}

@test "bloquea enlace del proyecto que apunta a destino protegido" {
  run run_hook 'linked-protected/alias/note.md'
  [ "$status" -eq 2 ]
}

@test "allowlist lógica no exime destino físico protegido" {
  mkdir -p "$TEST_ROOT/tests/fixtures"
  ln -s "$TEST_ROOT/projects/demo/private" "$TEST_ROOT/tests/fixtures/alias"
  run run_hook 'tests/fixtures/alias/note.md'
  [ "$status" -eq 2 ]
}

@test "allowlist física no exime ruta lógica protegida" {
  # La forma lógica coincide con N3; el destino resuelto coincide con la allowlist.
  ln -s "$TEST_ROOT/tests/fixtures" "$TEST_ROOT/.claude/external-memory/auto"
  run run_hook '.claude/external-memory/auto/note.md'
  [ "$status" -eq 2 ]
}

@test "permite ruta realmente externa (relativa al proyecto)" {
  run run_hook '../outside/plain.md'
  [ "$status" -eq 0 ]
}

@test "permite ruta realmente externa absoluta" {
  run run_hook "$BATS_TEST_TMPDIR/outside/plain.md"
  [ "$status" -eq 0 ]
}

@test "bloquea JSON malformado" {
  run bash -c 'printf %s "{malformed" | CLAUDE_PROJECT_DIR="$1" SAVIA_HOOK_PROFILE=security bash "$1/.claude/hooks/block-sensitive-tracking.sh"' _ "$TEST_ROOT"
  [ "$status" -eq 2 ]
}

@test "bloquea si jq no está disponible" {
  local no_jq="$BATS_TEST_TMPDIR/no-jq"
  mkdir -p "$no_jq"
  for tool in bash dirname realpath timeout sed grep; do
    command -v "$tool" >/dev/null && ln -s "$(command -v "$tool")" "$no_jq/$tool"
  done
  run bash -c 'printf %s "{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\".claude/external-memory/auto/x\"}}" | PATH="$2" CLAUDE_PROJECT_DIR="$1" SAVIA_HOOK_PROFILE=security bash "$1/.claude/hooks/block-sensitive-tracking.sh"' _ "$TEST_ROOT" "$no_jq"
  [ "$status" -eq 2 ]
}

@test "bloquea Write/Edit sin file_path, con null o sin tool_input (esquema incompleto)" {
  local json
  for json in \
    '{"tool_name":"Write","tool_input":{}}' \
    '{"tool_name":"Write","tool_input":{"file_path":null}}' \
    '{"tool_name":"Edit","tool_input":{"file_path":""}}' \
    '{"tool_name":"Write"}'; do
    run bash -c 'printf %s "$2" | CLAUDE_PROJECT_DIR="$1" SAVIA_HOOK_PROFILE=security bash "$1/.claude/hooks/block-sensitive-tracking.sh"' _ "$TEST_ROOT" "$json"
    [ "$status" -eq 2 ] || { echo "pasó: $json"; return 1; }
  done
}
