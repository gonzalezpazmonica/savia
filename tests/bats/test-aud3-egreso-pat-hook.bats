#!/usr/bin/env bats
# test-aud3-egreso-pat-hook.bats — arreglos de la auditoría externa de egreso
# para block-pat-file-write.sh (hook) y scripts/block-pat-file-write.sh (auxiliar).
# El hook bajo prueba se puede apuntar con PAT_HOOK_UNDER_TEST (parche en /tmp).

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  HOOK="${PAT_HOOK_UNDER_TEST:-$REPO_ROOT/.claude/hooks/block-pat-file-write.sh}"
  AUX="$REPO_ROOT/scripts/block-pat-file-write.sh"
  unset SAVIA_PAT_BLOCK
  cd "$REPO_ROOT"
}

# ── P2: entrada inválida o dependencias ausentes no son permiso ───────────────

@test "aud3 P2 hook: JSON truncado por stdin bloquea (2)" {
  run bash -c "printf '%s' '{\"tool_input\":{\"file_path\":\"scripts/a.txt' | bash '$HOOK'"
  [ "$status" -eq 2 ]
}

@test "aud3 P2 hook: stdin vacío bloquea (2)" {
  run bash -c "bash '$HOOK' < /dev/null"
  [ "$status" -eq 2 ]
}

@test "aud3 P2 hook: ruta no textual bloquea (2)" {
  run bash -c "printf '%s' '{\"tool_input\":{\"file_path\":42}}' | bash '$HOOK'"
  [ "$status" -eq 2 ]
}

@test "aud3 P2 hook: sin jq bloquea (2)" {
  local bin="$BATS_TEST_TMPDIR/bin" t
  mkdir -p "$bin"
  for t in bash cat timeout tr basename dirname git realpath; do
    ln -s "$(command -v "$t")" "$bin/$t"
  done
  run env PATH="$bin" "$bin/bash" -c "printf '%s' '{\"tool_input\":{\"file_path\":\"scripts/a.txt\"}}' | bash '$HOOK'"
  [ "$status" -eq 2 ]
}

@test "aud3 P2 hook: un SAVIA_PAT_BLOCK distinto de off no desactiva el hook" {
  SAVIA_PAT_BLOCK=maybe run bash "$HOOK" --path scripts/pat.txt
  [ "$status" -eq 2 ]
}

# ── P2: Git manda dentro del repositorio y la ruta se canonicaliza ────────────

@test "aud3 P2 hook: directorio 'secrets' no ignorado por Git no es excepción" {
  local r="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$r/secrets"
  git -C "$r" init -q
  run bash "$HOOK" --path "$r/secrets/api-token.json"
  [ "$status" -eq 2 ]
}

@test "aud3 P2 hook: lo que Git ignora sigue permitido" {
  local r="$BATS_TEST_TMPDIR/repo2"
  mkdir -p "$r/secrets"
  git -C "$r" init -q
  printf 'secrets/\n' > "$r/.gitignore"
  run bash "$HOOK" --path "$r/secrets/api-token.json"
  [ "$status" -eq 0 ]
}

@test "aud3 P2 hook: docs/../scripts/pat.txt se resuelve y bloquea" {
  run bash "$HOOK" --path docs/../scripts/pat.txt
  [ "$status" -eq 2 ]
}

@test "aud3 P2 hook: un directorio 'tests' ajeno a las raíces del repo no exime" {
  local r="$BATS_TEST_TMPDIR/repo3"
  mkdir -p "$r/src/tests"
  git -C "$r" init -q
  run bash "$HOOK" --path "$r/src/tests/api-token.json"
  [ "$status" -eq 2 ]
}

# ── P2: el auxiliar comparte contrato con el hook y no refleja stdin ──────────

@test "aud3 P2 aux: JSON por stdin con ruta PAT bloquea igual que --path" {
  run bash -c "printf '%s' '{\"tool_input\":{\"file_path\":\"scripts/pat.txt\"}}' | bash '$AUX'"
  [ "$status" -eq 2 ]
}

@test "aud3 P2 aux: JSON inválido por stdin bloquea (2)" {
  run bash -c "printf '%s' '{\"tool_input\":' | bash '$AUX'"
  [ "$status" -eq 2 ]
}

@test "aud3 P2 aux: nunca refleja el contenido de stdin" {
  run bash -c "printf '%s' '{\"tool_input\":{\"file_path\":\"README.md\",\"content\":\"MARCADOR-STDIN-555 ANTHROPIC_API_KEY\"}}' | bash '$AUX'"
  [[ "$output" != *"MARCADOR-STDIN-555"* ]]
}

@test "aud3 P2 aux: comparte la regla de nombres del hook (secret.txt bloquea)" {
  run bash "$AUX" --path scripts/secret.txt
  [ "$status" -eq 2 ]
}
