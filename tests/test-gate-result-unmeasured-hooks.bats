#!/usr/bin/env bats
bats_require_minimum_version 1.5.0
# SE-453 S2 — los hooks no marcados que sin jq no hacen su trabajo dejan una línea de «no medido».
# Ref: docs/specs/SE-453-gate-result-contract.spec.md · Contrato: docs/rules/domain/gate-result-contract.md

# Pieza común que cambia: hook_unmeasured_record / hook_unmeasured_exit.
HOOK=".claude/hooks/lib/hook-input.sh"

# Hooks que sin jq salen 0 sin evaluar nada (complementa los ya cubiertos con hook_unmeasured_exit).
HOOKS="ast-quality-gate-hook blast-radius-hook context-sanitize-input context-drop-after-use
  context-origin-stamp subagent-audience-filter decision-trace-capture learning-capture-hook"
# Filtros: además de registrar, deben devolver la entrada intacta.
FILTERS="context-drop-after-use context-origin-stamp subagent-audience-filter"
INPUT='{"tool_name":"Read","tool_input":{"file_path":"notas.md"},"tool_response":{"output":"hola"}}'

setup_file() {
  export NOJQ="$BATS_FILE_TMPDIR/nojq"
  mkdir -p "$NOJQ"
  local f
  for f in /usr/bin/*; do
    [[ "${f##*/}" != jq && -x "$f" ]] && ln -sf "$f" "$NOJQ/${f##*/}"
  done
}

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  # SE453_HOOKS_DIR permite probar el parche sobre una copia antes de aplicarlo.
  HOOKS_DIR="${SE453_HOOKS_DIR:-$REPO_ROOT/.claude/hooks}"
  PROJ="$(mktemp -d -p "$BATS_TEST_TMPDIR")"
  LOG="$PROJ/output/unmeasured-gates.jsonl"
  # decision-trace y learning-capture salen antes si el proyecto no trae su script.
  mkdir -p "$PROJ/scripts"
  : > "$PROJ/scripts/decision-trace-writer.py"
  : > "$PROJ/scripts/learning-proposal.sh"
}

teardown() {
  cd "$REPO_ROOT" || return 1
  rm -rf -- "${BATS_TEST_TMPDIR:?}/${PROJ##*/}"
}

# run_hook <hook> <PATH>: ejecuta el hook desde un proyecto vacío, sin escribir en el repo.
run_hook() {
  cd "$PROJ" || return 1
  printf '%s' "$INPUT" | env PATH="$2" CLAUDE_PROJECT_DIR="$PROJ" HOME="$PROJ" \
    SAVIA_HOOK_PROFILE=strict SAVIA_BLAST_RADIUS=on SAVIA_DECISION_TRACE=on /usr/bin/bash "$HOOKS_DIR/$1.sh"
}

@test "S2: sin jq, cada hook no marcado sale 0 y registra missing_tool con su nombre" {
  local hook failed=""
  for hook in $HOOKS; do
    run run_hook "$hook" "$NOJQ"
    [ "$status" -eq 0 ] || failed+=" $hook:exit=$status"
    grep -qF "\"hook\":\"$hook\",\"reason\":\"missing_tool\"" "$LOG" 2>/dev/null || failed+=" $hook:sin-registro"
  done
  echo "fallan:$failed"
  [ -z "$failed" ]
  python3 -c 'import json,sys; [json.loads(l) for l in open(sys.argv[1])]' "$LOG"
}

@test "S2: sin jq, los filtros devuelven la entrada intacta" {
  local hook
  for hook in $FILTERS; do
    run --separate-stderr run_hook "$hook" "$NOJQ"
    echo "$hook → $output"
    [ "$status" -eq 0 ]
    [ "$output" = "$INPUT" ]
  done
}

@test "S2: hook_unmeasured_exit sigue saliendo 0 y registrando (hooks ya cubiertos)" {
  run run_hook acm-turn-marker "$NOJQ"
  [ "$status" -eq 0 ]
  grep -qF '"hook":"acm-turn-marker","reason":"missing_tool"' "$LOG"
}

@test "S2 negativo: con jq ningún hook deja línea de no medido" {
  command -v jq >/dev/null
  local hook
  for hook in $HOOKS; do
    run run_hook "$hook" "$PATH"
    [ "$status" -eq 0 ]
  done
  [ ! -e "$LOG" ]
}

@test "seguridad: los hooks tocados tienen sintaxis válida y usan set -uo pipefail" {
  local hook
  for hook in $HOOKS; do
    bash -n "$HOOKS_DIR/$hook.sh"
    grep -qE '^set -[a-z]*u[a-z]* ?(-o )?pipefail|^set -uo pipefail' "$HOOKS_DIR/$hook.sh"
  done
  bash -n "$HOOKS_DIR/lib/hook-input.sh"
}

@test "boundary empty: con entrada vacía y sin jq no hay nada que medir ni registro" {
  local hook
  INPUT=""
  for hook in $HOOKS; do
    run run_hook "$hook" "$NOJQ"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
  done
  [ ! -e "$LOG" ]
}

@test "boundary: repetir el mismo día no duplica la línea" {
  local i
  for i in 1 2 3; do run_hook context-origin-stamp "$NOJQ" >/dev/null; done
  [ "$(wc -l < "$LOG")" -eq 1 ]
}

@test "boundary error: con output/ nonexistent como directorio (es un fichero) el filtro sigue devolviendo la entrada" {
  : > "$PROJ/output"
  run --separate-stderr run_hook context-origin-stamp "$NOJQ"
  [ "$status" -eq 0 ]
  [ "$output" = "$INPUT" ]
}

@test "S2 negativo: blast-radius apagado no registra nada aunque falte jq" {
  cd "$PROJ"
  printf '%s' "$INPUT" | env PATH="$NOJQ" CLAUDE_PROJECT_DIR="$PROJ" SAVIA_BLAST_RADIUS=off \
    /usr/bin/bash "$HOOKS_DIR/blast-radius-hook.sh"
  [ ! -e "$LOG" ]
}
