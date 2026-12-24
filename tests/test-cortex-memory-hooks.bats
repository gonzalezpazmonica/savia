#!/usr/bin/env bats
# SE-576 S1: los cuatro hooks son envoltorios de scripts/cortex-memory.py. Apagados de
# fábrica, delegan cuando se encienden y solo la pregunta de memoria mala sale con 2.
# Ref: docs/specs/SE-576-cortex-memoria-de-savia.spec.md

setup() {
  set -uo pipefail
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  HOOKS="${CORTEX_HOOKS_DIR:-$REPO_ROOT/.claude/hooks}"
  export HOME="$BATS_TEST_TMPDIR/home"
  export CLAUDE_CODE_ENTRYPOINT=cli CLAUDE_CODE_SESSION_ATTENDED=1
  unset CLAUDE_JOB_DIR
  export CLAUDE_CODE_EXECPATH="/opt/claude/versions/2.1.354"
  unset AI_AGENT
  STATE="$HOME/.savia/cortex-memory"
  mkdir -p "$HOME"
  MALA='{"session_id":"s","tool_use_id":"u","tool_name":"AskUserQuestion","tool_input":{"questions":[{"question":"¿Guardo esto? «Algo que nadie propuso». Sale de lo que decidiste hoy.","header":"Memoria","options":[{"label":"Guardar"},{"label":"No guardar"}]}]}}'
  MENSAJE='{"session_id":"s","prompt":"¿qué recuerdas?"}'
}

teardown() {
  rm -rf "${BATS_TEST_TMPDIR:?}/home"
}

hook() { run bash -c 'printf %s "$2" | bash "$1"' _ "$HOOKS/cortex-memory-$1.sh" "$2"; }

enciende() {
  mkdir -p "$STATE"
  printf '{"enabled": %s, "cli": "%s/no-hay/cli.ts", "versiones": ["2.1.354"]}' "${1:-true}" "$HOME" >"$STATE/config.json"
}

@test "los cuatro hooks existen, son ejecutables y usan set -uo pipefail" {
  local h
  for h in prompt ask-pre ask-post stop; do
    [ -x "$HOOKS/cortex-memory-$h.sh" ]
    grep -q '^set -uo pipefail$' "$HOOKS/cortex-memory-$h.sh"
    grep -q "cortex-memory.py\" hook $h\$" "$HOOKS/cortex-memory-$h.sh"
  done
}

@test "missing: sin fichero de configuración salen 0, callados y sin crear nada" {
  local h
  for h in prompt ask-pre ask-post stop; do
    hook "$h" "$MALA"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
  [ ! -e "$HOME/.savia" ]
}

@test "disabled: con enabled false no bloquean ni escriben" {
  enciende false
  hook ask-pre "$MALA"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  hook prompt "$MENSAJE"
  [ -z "$output" ]
  [ ! -e "$STATE/estado.json" ]
}

@test "block: encendido, una pregunta de memoria sin pendiente sale con 2" {
  enciende
  hook ask-pre "$MALA"
  [ "$status" -eq 2 ]
  [[ "$output" == *"no muestro esta pregunta"* ]]
}

@test "encendido, el mensaje llega al adaptador y sin Cortex lo dice" {
  enciende
  hook prompt "$MENSAJE"
  [ "$status" -eq 0 ]
  [[ "$output" == *"ahora no hay memoria verificada"* ]]
  [[ "$output" == *"falta Cortex"* ]]
}

@test "encendido, ask-post y stop sin pendientes no dicen nada" {
  enciende
  hook ask-post "$MALA"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  hook stop '{"session_id":"s","stop_hook_active":false}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "boundary: una configuración de zero bytes deja los cuatro callados" {
  mkdir -p "$STATE"
  : >"$STATE/config.json"
  local h
  for h in prompt ask-pre ask-post stop; do
    hook "$h" "$MALA"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
  [ ! -e "$STATE/estado.json" ]
}

@test "large: un mensaje de 100 KB pasa sin bloquear ni escribir en Cortex" {
  enciende
  local grande
  grande="$(printf 'palabra %.0s' $(seq 1 12500))"
  hook prompt "{\"session_id\":\"s\",\"prompt\":\"$grande\"}"
  [ "$status" -eq 0 ]
  [[ "$output" != *'"block"'* ]]
  [ ! -e "$STATE/cortex.sqlite" ]
}

@test "empty: entrada vacía o rota no bloquea ni escribe en Cortex" {
  enciende
  local h
  for h in prompt ask-pre ask-post stop; do
    hook "$h" ""
    [ "$status" -eq 0 ]
    hook "$h" "{roto"
    [ "$status" -eq 0 ]
  done
  [ ! -e "$STATE/cortex.sqlite" ]
}

@test "registro: por la ruta .opencode/hooks del parche, apaga la memoria apaga" {
  enciende
  HOOKS="$REPO_ROOT/.opencode/hooks"
  hook prompt '{"session_id":"s","prompt":"Apaga la memoria."}'
  [ "$status" -eq 0 ]
  [[ "$output" == *"Memoria apagada"* ]]
  grep -q '"enabled": false' "$STATE/config.json"
}

# ── Revisión r1 ──────────────────────────────────────────────────────────────

@test "cabecera: el hook de mensajes declara que recoge «recuerda que…»" {
  sed -n '1,/^set /p' "$HOOKS/cortex-memory-prompt.sh" | grep -qi 'recuerda que'
}

@test "confidencialidad: el adaptador pasa el escáner del repositorio" {
  local t="$BATS_TEST_TMPDIR/escaner"
  mkdir -p "$t/scripts" "$t/.claude/hooks/lib"
  cp "$REPO_ROOT/scripts/confidentiality-scan.sh" "$REPO_ROOT/scripts/confidentiality-allowlist.txt" "$t/scripts/"
  cp "$REPO_ROOT/.claude/hooks/lib/gate-result.sh" "$t/.claude/hooks/lib/"
  git -C "$t" init -q
  cp "$REPO_ROOT/scripts/cortex-memory.py" "$t/scripts/cortex-memory.py"
  git -C "$t" add scripts/cortex-memory.py
  run bash "$t/scripts/confidentiality-scan.sh" --staged
  [ "$status" -eq 0 ]
  [[ "$output" != *"Credentials detected"* ]]
  [[ "$output" != *"Real emails found"* ]]
}
