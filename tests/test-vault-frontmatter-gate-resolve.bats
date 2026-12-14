#!/usr/bin/env bats
# vault-frontmatter-gate.sh: valida el documento resultante (Edit parcial, MultiEdit), resuelve
# enlaces simbólicos antes de decidir el alcance y falla cerrado si no puede evaluar.
# Hallazgos P1-3, P1-5 y P2-1 de la auditoría externa dome-guard-adb.

HOOK=".claude/hooks/vault-frontmatter-gate.sh"

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  REPO="$(pwd)"
  export SAVIA_WORKSPACE_DIR="$REPO"
  export CLAUDE_PROJECT_DIR="$REPO"
  unset SAVIA_VAULT_GATE_ENABLED
  T="$(mktemp -d "${BATS_TEST_TMPDIR:-/tmp}/gate-XXXXXX")"
  V="$T/projects/aurora_main/aurora-monica/vault/00-Inbox"
  mkdir -p "$V"
  DOC='---
entity_type: inbox
project: aurora
title: Capture
confidentiality: N4
created: 2026-05-07
updated: 2026-05-07
---

body line'
  printf '%s' "$DOC" > "$V/x.md"
}

teardown() { rm -rf "$T"; }

# ── P1-3: Edit / MultiEdit sobre el documento completo ──────────────────────

@test "Edit parcial que borra un campo obligatorio bloquea" {
  payload=$(jq -n --arg p "$V/x.md" --arg o "title: Capture
" --arg n "" '{tool_input:{file_path:$p,old_string:$o,new_string:$n}}')
  run bash "$HOOK" <<< "$payload"
  [ "$status" -eq 2 ]
}

@test "Edit parcial que solo cambia el cuerpo pasa" {
  payload=$(jq -n --arg p "$V/x.md" --arg o "body line" --arg n "otra linea" \
    '{tool_input:{file_path:$p,old_string:$o,new_string:$n}}')
  run bash "$HOOK" <<< "$payload"
  [ "$status" -eq 0 ]
}

@test "Edit con old_string ausente del fichero no se puede evaluar: bloquea" {
  payload=$(jq -n --arg p "$V/x.md" --arg o "no esta" --arg n "$DOC" \
    '{tool_input:{file_path:$p,old_string:$o,new_string:$n}}')
  run bash "$HOOK" <<< "$payload"
  [ "$status" -eq 2 ]
}

@test "MultiEdit que borra un campo obligatorio bloquea" {
  payload=$(jq -n --arg p "$V/x.md" --arg o "title: Capture
" '{tool_input:{file_path:$p,edits:[{old_string:"body line",new_string:"b"},{old_string:$o,new_string:""}]}}')
  run bash "$HOOK" <<< "$payload"
  [ "$status" -eq 2 ]
}

@test "MultiEdit inocuo pasa" {
  payload=$(jq -n --arg p "$V/x.md" \
    '{tool_input:{file_path:$p,edits:[{old_string:"body line",new_string:"b"}]}}')
  run bash "$HOOK" <<< "$payload"
  [ "$status" -eq 0 ]
}

# ── P1-5: enlaces simbólicos ────────────────────────────────────────────────

@test "enlace externo al vault con proyecto equivocado bloquea igual que la ruta real" {
  mkdir -p "$T/ext"
  ln -s "$V" "$T/ext/enlace"
  wrong='---
entity_type: inbox
project: otro
title: Capture
confidentiality: N4
created: 2026-05-07
updated: 2026-05-07
---

body'
  real=$(jq -n --arg p "$V/y.md" --arg c "$wrong" '{tool_input:{file_path:$p,content:$c}}')
  viaLink=$(jq -n --arg p "$T/ext/enlace/y.md" --arg c "$wrong" '{tool_input:{file_path:$p,content:$c}}')
  run bash "$HOOK" <<< "$real"
  [ "$status" -eq 2 ]
  run bash "$HOOK" <<< "$viaLink"
  [ "$status" -eq 2 ]
}

# ── P2-1: no puede evaluar → bloquea ────────────────────────────────────────

@test "JSON truncado bloquea con diagnóstico" {
  run bash "$HOOK" <<< '{"tool_input":{"file_path":"projects/aurora_main/aurora-monica/vault/00-Inbox/x.md","content":"abc'
  [ "$status" -eq 2 ]
  [[ "$output" == *"vault-frontmatter-gate"* ]]
}

@test "sin validador y escritura protegida bloquea con diagnóstico" {
  W="$T/ws"; mkdir -p "$W"
  payload=$(jq -n --arg p "$V/z.md" --arg c "# sin frontmatter" '{tool_input:{file_path:$p,content:$c}}')
  run env SAVIA_WORKSPACE_DIR="$W" CLAUDE_PROJECT_DIR="$W" bash -c 'bash "$1" <<< "$2"' _ "$HOOK" "$payload"
  [ "$status" -eq 2 ]
  [[ "$output" == *"vault-frontmatter-gate"* ]]
}

@test "sin validador y fuera de alcance sigue pasando" {
  W="$T/ws"; mkdir -p "$W"
  payload='{"tool_input":{"file_path":"docs/foo.md","content":"# foo"}}'
  run env SAVIA_WORKSPACE_DIR="$W" CLAUDE_PROJECT_DIR="$W" bash -c 'bash "$1" <<< "$2"' _ "$HOOK" "$payload"
  [ "$status" -eq 0 ]
}
