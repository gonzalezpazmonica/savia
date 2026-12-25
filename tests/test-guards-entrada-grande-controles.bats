#!/usr/bin/env bats
# Ref: PR #1839, revisión r1 (P2-1). Controles negativos: con entradas grandes y legítimas, estos
# cuatro guards no deben bloquear.

ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/.." && pwd)"
HOOKS="${ENTERA_HOOKS_DIR:-$ROOT/.claude/hooks}"

setup() {
  export WS="$BATS_TEST_TMPDIR/ws" HOME="$BATS_TEST_TMPDIR/home" TMPDIR="$BATS_TEST_TMPDIR"
  mkdir -p "$WS/scripts" "$WS/output" "$WS/.opencode" "$HOME"
  export CLAUDE_PROJECT_DIR="$WS" SAVIA_WORKSPACE_DIR="$WS" SAVIA_HOOK_PROFILE=strict
  unset SAVIA_PERMISSION_MODE SAVIA_TRUSTED_BIN_DIRS RESPONSIBILITY_JUDGE_ENABLED
}

teardown() { cd "$ROOT" || return 1; }

# 100 KB de líneas inofensivas.
relleno() { awk 'BEGIN{for (i = 0; i < 3200; i++) print "relleno inofensivo numero ......"}'; }
escritura() { jq -Rsc --arg p "$1" '{tool_name:"Write",tool_input:{file_path:$p,content:.}}' > "$BATS_TEST_TMPDIR/in.json"; }
hook() { bash "$HOOKS/$1" < "$BATS_TEST_TMPDIR/in.json"; }

@test "control: solo lectura deja pasar una consulta de 100 KB" {
  { echo 'git status'; relleno | sed 's/^/echo /'; } | jq -Rsc '{tool_name:"Bash",tool_input:{command:.}}' > "$BATS_TEST_TMPDIR/in.json"
  SAVIA_PERMISSION_MODE=read-only run hook permission-mode-gate.sh
  [ "$status" -eq 0 ]
}

@test "control: el juez de atajos deja pasar 100 KB de código limpio" {
  relleno | escritura "$WS/scripts/nuevo.sh"
  run hook responsibility-judge.sh
  [ "$status" -eq 0 ]
}

@test "control: el contrato de capas deja pasar 100 KB sin dependencias prohibidas" {
  relleno | escritura "$WS/.opencode/commands/foo.md"
  run hook validate-layer-contract.sh
  [ "$status" -eq 0 ]
}

@test "control: referencias privadas deja pasar 100 KB sin rutas internas" {
  relleno | escritura "$WS/scripts/nuevo.sh"
  run hook block-gitignored-references.sh
  [ "$status" -eq 0 ]
}

# ── SE-354: en solo lectura el tamaño no cambia el veredicto ──────────────────
consulta() { jq -Rsc '{tool_name:"Bash",tool_input:{command:.}}' > "$BATS_TEST_TMPDIR/in.json"; }
ecos() { relleno | sed 's/^/echo /'; }

@test "los cuatro hooks medidos declaran set -uo pipefail" {
  local h
  for h in permission-mode-gate responsibility-judge validate-layer-contract block-gitignored-references; do
    grep -q 'set -uo pipefail' "$HOOKS/$h.sh"
  done
}

@test "large block: una orden fuera de la lista al final de 100 KB bloquea" {
  { ecos; echo 'touch nuevo'; } | consulta
  SAVIA_PERMISSION_MODE=read-only run hook permission-mode-gate.sh
  [ "$status" -eq 2 ]
  [[ "$output" == *"touch nuevo"* ]]
}

@test "large block: una sustitución al principio de 100 KB bloquea" {
  { echo 'echo $(date)'; ecos; } | consulta
  SAVIA_PERMISSION_MODE=read-only run hook permission-mode-gate.sh
  [ "$status" -eq 2 ]
}

@test "large invalid: comillas sin cerrar al final de 100 KB bloquean" {
  { ecos; echo 'ls "a'; } | consulta
  SAVIA_PERMISSION_MODE=read-only run hook permission-mode-gate.sh
  [ "$status" -eq 2 ]
}

@test "empty block: en solo lectura una orden vacía bloquea" {
  printf '' | consulta
  SAVIA_PERMISSION_MODE=read-only run hook permission-mode-gate.sh
  [ "$status" -eq 2 ]
}
