#!/usr/bin/env bats
# Auditoría externa Codex (credential-leak-hooks, SHA bc04e00f5): P1 1-4, P2 5-7.
# Cada test usa la entrada exacta del bypass. Todo en directorio temporal; sin red ni ~/.savia.

REPO="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
PATW="$REPO/.claude/hooks/block-pat-file-write.sh"
LEAK="$REPO/.claude/hooks/block-credential-leak.sh"
TRACK="$REPO/.claude/hooks/block-sensitive-tracking.sh"
# Token sintético con forma de GitHub PAT, montado en tiempo de ejecución.
TOK="ghp_$(printf 'A%.0s' $(seq 1 40))"

setup() {
  export SAVIA_HOOK_PROFILE=standard
  export CLAUDE_PROJECT_DIR="$BATS_TEST_TMPDIR/proj"
  mkdir -p "$CLAUDE_PROJECT_DIR/scripts" "$CLAUDE_PROJECT_DIR/src"
  cd "$CLAUDE_PROJECT_DIR"
}

# --- P1.1 contenido de Write/Edit y comandos que reconstruyen el secreto ---

@test "P1.1 Write con token en content se bloquea" {
  run bash -c "jq -n --arg c '$TOK' '{tool_name:\"Write\",tool_input:{file_path:\"src/settings.txt\",content:\$c}}' | bash '$PATW'"
  [ "$status" -eq 2 ]
}

@test "P1.1 Edit con token en new_string se bloquea" {
  run bash -c "jq -n --arg c '$TOK' '{tool_name:\"Edit\",tool_input:{file_path:\"src/settings.txt\",old_string:\"x\",new_string:\$c}}' | bash '$PATW'"
  [ "$status" -eq 2 ]
}

@test "P1.1 Write sin secreto en content sigue permitido" {
  run bash -c "echo '{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"src/a.txt\",\"content\":\"hola mundo\"}}' | bash '$PATW'"
  [ "$status" -eq 0 ]
}

@test "P1.1 Bash con token fragmentado por comillas se bloquea" {
  run bash -c "jq -n '{tool_input:{command:\"echo gh\\\"\\\"p_$(printf 'A%.0s' $(seq 1 40)) > /tmp/x\"}}' | bash '$LEAK'"
  [ "$status" -eq 2 ]
}

@test "P1.1 Bash con token en base64 decodificado se bloquea" {
  B64=$(printf '%s' "$TOK" | base64 -w0)
  run bash -c "jq -n --arg b '$B64' '{tool_input:{command:(\"echo \" + \$b + \" | base64 -d > /tmp/x\")}}' | bash '$LEAK'"
  [ "$status" -eq 2 ]
}

# --- P1.2 fail-closed del guard de rutas ---

@test "P1.2 JSON truncado con ruta PAT bloquea" {
  run bash -c "printf '%s' '{\"tool_input\":{\"file_path\":\"scripts/pat.txt\"' | bash '$PATW'"
  [ "$status" -eq 2 ]
}

@test "P1.2 sin jq y entrada no vacía bloquea" {
  BIN="$BATS_TEST_TMPDIR/bin"; mkdir -p "$BIN"
  for c in dirname timeout cat sed grep head tr basename git; do p=$(command -v "$c") && ln -sf "$p" "$BIN/$c"; done
  run env PATH="$BIN" "$(command -v bash)" -c "printf '%s' '{\"tool_input\":{\"file_path\":\"scripts/pat.txt\"}}' | '$(command -v bash)' '$PATW'"
  [ "$status" -eq 2 ]
}

@test "P1.2 JSON válido sin ruta sigue permitido" {
  run bash -c "echo '{\"tool_input\":{}}' | bash '$PATW'"
  [ "$status" -eq 0 ]
}

# --- P1.3 excepciones acotadas ---

@test "P1.3 scripts/test-pat.txt se bloquea" {
  run bash -c "echo '{\"tool_input\":{\"file_path\":\"scripts/test-pat.txt\"}}' | bash '$PATW'"
  [ "$status" -eq 2 ]
}

@test "P1.3 scripts/tests/pat.txt se bloquea" {
  run bash -c "echo '{\"tool_input\":{\"file_path\":\"scripts/tests/pat.txt\"}}' | bash '$PATW'"
  [ "$status" -eq 2 ]
}

@test "P1.3 scripts/docs/pat.txt se bloquea" {
  run bash -c "echo '{\"tool_input\":{\"file_path\":\"scripts/docs/pat.txt\"}}' | bash '$PATW'"
  [ "$status" -eq 2 ]
}

@test "P1.3 la raíz tests/ y docs/ sigue exenta" {
  run bash -c "echo '{\"tool_input\":{\"file_path\":\"tests/fixtures/pat.txt\"}}' | bash '$PATW'"
  [ "$status" -eq 0 ]
  run bash -c "echo '{\"tool_input\":{\"file_path\":\"docs/pat.md\"}}' | bash '$PATW'"
  [ "$status" -eq 0 ]
}

# --- P1.4 cableado ---

@test "P1.4 settings.json registra block-sensitive-tracking en PreToolUse Write|Edit" {
  run jq -e '[.hooks.PreToolUse[] | select((.matcher|test("Write")) and (.matcher|test("Edit")))
      | .hooks[].command | select(test("block-sensitive-tracking"))] | length > 0' "$REPO/.claude/settings.json"
  [ "$status" -eq 0 ]
}

# --- P2.5 enlace simbólico ---

@test "P2.5 Write a un symlink que apunta a scripts/devops-pat se bloquea" {
  ln -s scripts/devops-pat normal.txt
  run bash -c "echo '{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"normal.txt\",\"content\":\"x\"}}' | bash '$PATW'"
  [ "$status" -eq 2 ]
}

@test "P2.5 Edit con symlink en el directorio padre se bloquea" {
  mkdir -p real; ln -s real/pat.txt dest.txt
  run bash -c "echo '{\"tool_name\":\"Edit\",\"tool_input\":{\"file_path\":\"dest.txt\",\"old_string\":\"a\",\"new_string\":\"b\"}}' | bash '$PATW'"
  [ "$status" -eq 2 ]
}

# --- P2.6 block-sensitive-tracking sin jq ---

@test "P2.6 sin jq y Write a ruta protegida no pasa" {
  mkdir -p config; printf 'levels:\n  N3:\n    - "data/relacion/**"\n' > config/sensitive-paths.yaml
  BIN="$BATS_TEST_TMPDIR/bin"; mkdir -p "$BIN"
  for c in dirname timeout cat sed grep head date mkdir tr basename; do p=$(command -v "$c") && ln -sf "$p" "$BIN/$c"; done
  run env PATH="$BIN" "$(command -v bash)" -c "printf '%s' '{\"tool_name\":\"Write\",\"tool_input\":{\"file_path\":\"data/relacion/x.md\"}}' | '$(command -v bash)' '$TRACK'"
  [ "$status" -eq 2 ]
}

# --- P2.7 entrada no JSON ---

@test "P2.7 texto que no es JSON en block-credential-leak bloquea" {
  run bash -c "echo 'not valid json' | bash '$LEAK'"
  [ "$status" -eq 2 ]
}

@test "P2.7 entrada vacía sigue permitida" {
  run bash -c "echo '{}' | bash '$LEAK'"
  [ "$status" -eq 0 ]
}
