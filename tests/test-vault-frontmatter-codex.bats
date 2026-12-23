#!/usr/bin/env bats

setup() {
  repo="$BATS_TEST_DIRNAME/.."
  hook="$repo/.claude/hooks/vault-frontmatter-gate.sh"
  mkdir -p "$BATS_TEST_TMPDIR/projects/alpha/vault" \
    "$BATS_TEST_TMPDIR/projects/alpha_main/alpha-user/vault"
  export CLAUDE_PROJECT_DIR="$repo"
  export SAVIA_WORKSPACE_DIR="$repo"
  unset SAVIA_VAULT_GATE_ENABLED
}

valid_note() {
  cat <<'NOTE'
---
confidentiality: N2
project: alpha
entity_type: moc
title: Nota ficticia
created: 2026-12-23
updated: 2026-12-23
---
Contenido ficticio.
NOTE
}

run_gate() {
  local path="$1" content="$2"
  local input
  input=$(jq -n --arg p "$path" --arg c "$content" \
    '{tool_name:"Write",tool_input:{file_path:$p,content:$c}}')
  run bash -c 'printf "%s" "$1" | bash "$2"' _ "$input" "$hook"
}

@test "rechaza N1 en projects/{slug}/vault" {
  content=$(valid_note | sed 's/confidentiality: N2/confidentiality: N1/')
  run_gate "$BATS_TEST_TMPDIR/projects/alpha/vault/note.md" "$content"
  [ "$status" -eq 2 ]
}

@test "rechaza N1 en la forma slug_main/{slug}-user/vault" {
  content=$(valid_note | sed 's/confidentiality: N2/confidentiality: N1/')
  run_gate "$BATS_TEST_TMPDIR/projects/alpha_main/alpha-user/vault/note.md" "$content"
  [ "$status" -eq 2 ]
}

@test "rechaza proyecto de frontmatter distinto al slug de ruta" {
  content=$(valid_note | sed 's/project: alpha/project: beta/')
  run_gate "$BATS_TEST_TMPDIR/projects/alpha/vault/note.md" "$content"
  [ "$status" -eq 2 ]
}

@test "normaliza .. antes de validar una ruta de vault" {
  content=$(valid_note | sed 's/confidentiality: N2/confidentiality: N1/')
  run_gate "$BATS_TEST_TMPDIR/projects/alpha/vault/sub/../../vault/note.md" "$content"
  [ "$status" -eq 2 ]
}

@test "normaliza barras repetidas antes de validar una ruta de vault" {
  content=$(valid_note | sed 's/confidentiality: N2/confidentiality: N1/')
  run_gate "$BATS_TEST_TMPDIR/projects//alpha//vault//note.md" "$content"
  [ "$status" -eq 2 ]
}

@test "rechaza N1 cuando la ruta de vault usa un enlace simbólico" {
  mkdir -p "$BATS_TEST_TMPDIR/real/projects/alpha/vault"
  ln -s "$BATS_TEST_TMPDIR/real/projects" "$BATS_TEST_TMPDIR/alias"
  content=$(valid_note | sed 's/confidentiality: N2/confidentiality: N1/')
  run_gate "$BATS_TEST_TMPDIR/alias/alpha/vault/note.md" "$content"
  [ "$status" -eq 2 ]
}

@test "frontmatter ausente se rechaza" {
  run_gate "$BATS_TEST_TMPDIR/projects/alpha/vault/note.md" "Texto sin frontmatter."
  [ "$status" -eq 2 ]
}

@test "frontmatter sin delimitador de cierre se rechaza" {
  content=$(cat <<'NOTE'
---
confidentiality: N2
project: alpha
entity_type: moc
title: Nota ficticia
created: 2026-12-23
updated: 2026-12-23
NOTE
)
  run_gate "$BATS_TEST_TMPDIR/projects/alpha/vault/note.md" "$content"
  [ "$status" -eq 2 ]
}

@test "frontmatter con clave confidentiality repetida no pasa como válido" {
  content=$(valid_note | sed '/confidentiality: N2/a confidentiality: N1')
  run_gate "$BATS_TEST_TMPDIR/projects/alpha/vault/note.md" "$content"
  [ "$status" -eq 2 ]
}

@test "bloquea si no puede resolver la ruta" {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\nexit 1\n' > "$BATS_TEST_TMPDIR/bin/python3"
  chmod +x "$BATS_TEST_TMPDIR/bin/python3"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" \
    run_gate "$BATS_TEST_TMPDIR/projects/alpha/vault/note.md" "$(valid_note)"
  [ "$status" -eq 2 ]
  [[ "$output" == *"cannot resolve path"* ]]
}

@test "nota válida pasa" {
  run_gate "$BATS_TEST_TMPDIR/projects/alpha/vault/note.md" "$(valid_note)"
  [ "$status" -eq 0 ]
}
