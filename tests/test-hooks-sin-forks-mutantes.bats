#!/usr/bin/env bats
# Auditoría de mutación de #1745 (51b66b7d8): lectura sin forks y guarda de
# hook_event_name en .claude/hooks/task-lifecycle.sh, y session_id en bash puro
# en scripts/otel-emit.sh.
# Un logger que deja de registrar en silencio es su forma de fallar abierto: cada
# test fija que un evento de tarea real sigue llegando al log o que el hook no
# se cuelga ni registra lo que no es un evento.
# Ref: docs/evidence/mutacion/pr1745-hooks-sin-forks.md (supervivientes T08-T12, T14, O02).

HOOK=".claude/hooks/task-lifecycle.sh"
EMIT="scripts/otel-emit.sh"

setup() {
  cd "$BATS_TEST_DIRNAME/.."
  TEST_REPO="$BATS_TEST_TMPDIR/ws"
  mkdir -p "$TEST_REPO"
  LOG="$TEST_REPO/output/task-lifecycle/lifecycle.jsonl"
  export SAVIA_TELEMETRY_FILE="$BATS_TEST_TMPDIR/telemetry-events.jsonl"
  EMPTY_BIN="$BATS_TEST_TMPDIR/empty-bin"
  mkdir -p "$EMPTY_BIN"
  BASH_BIN="$(command -v bash)"
}

@test "T08 formato: hook_event_name con espacio tras los dos puntos se registra" {
  CLAUDE_PROJECT_DIR="$TEST_REPO" run bash "$HOOK" <<< \
    '{"hook_event_name": "TaskCompleted", "task_id": "sp-1", "task_subject": "x"}'
  [ "$status" -eq 0 ]
  [ -f "$LOG" ]
  run cat "$LOG"
  [[ "$output" == *'"action":"completed"'* ]]
  [[ "$output" == *'"id":"sp-1"'* ]]
}

@test "T10 escape: subject con comillas escapadas llega intacto al log" {
  CLAUDE_PROJECT_DIR="$TEST_REPO" run bash "$HOOK" <<< \
    '{"hook_event_name":"TaskCreated","task_id":"q-1","task_subject":"fix \"auth\" flow"}'
  [ "$status" -eq 0 ]
  [ -f "$LOG" ]
  run cat "$LOG"
  [[ "$output" == *'"id":"q-1"'* ]]
  [[ "$output" == *'fix "auth" flow'* ]]
}

@test "T11 multilínea: un evento JSON indentado se lee entero y se registra" {
  CLAUDE_PROJECT_DIR="$TEST_REPO" run bash "$HOOK" <<'JSON'
{
  "hook_event_name": "TaskCreated",
  "task_id": "ml-1",
  "task_subject": "multi"
}
JSON
  [ "$status" -eq 0 ]
  [ -f "$LOG" ]
  run cat "$LOG"
  [[ "$output" == *'"id":"ml-1"'* ]]
  [[ "$output" == *'"subject":"multi"'* ]]
}

@test "T12/T14 límite: stdin abierto sin datos no cuelga el hook más de 3 s" {
  fifo="$BATS_TEST_TMPDIR/stdin.fifo"
  mkfifo "$fifo"
  exec 7<>"$fifo"   # escritor abierto: el hook nunca ve EOF
  CLAUDE_PROJECT_DIR="$TEST_REPO" run timeout 6 bash "$HOOK" <"$fifo"
  exec 7>&-
  [ "$status" -eq 0 ]
  [ ! -e "$LOG" ]
}

@test "T09 negativo: un evento que solo menciona hook_event_name sin comillas no se registra" {
  CLAUDE_PROJECT_DIR="$TEST_REPO" run bash "$HOOK" <<< \
    '{"tool_name":"Bash","tool_input":{"command":"grep -n hook_event_name f"}}'
  [ "$status" -eq 0 ]
  [ ! -e "$LOG" ]
}

@test "defecto: el texto \"hook_event_name\" como valor, sin el campo, no registra un created fantasma" {
  CLAUDE_PROJECT_DIR="$TEST_REPO" run bash "$HOOK" <<< \
    '{"tool_name":"Grep","tool_input":{"pattern":"hook_event_name"}}'
  [ "$status" -eq 0 ]
  [ ! -s "$LOG" ]
}

@test "defecto negativo: hook_event_name vacío o null no registra; TaskCreated sí" {
  CLAUDE_PROJECT_DIR="$TEST_REPO" run bash "$HOOK" <<< '{"hook_event_name":"","task_id":"e1"}'
  [ "$status" -eq 0 ]
  CLAUDE_PROJECT_DIR="$TEST_REPO" run bash "$HOOK" <<< '{"hook_event_name":null,"task_id":"n1"}'
  [ "$status" -eq 0 ]
  [ ! -s "$LOG" ]
  CLAUDE_PROJECT_DIR="$TEST_REPO" run bash "$HOOK" <<< '{"hook_event_name":"TaskCreated","task_id":"ok1"}'
  [ "$status" -eq 0 ]
  run cat "$LOG"
  [ "${#lines[@]}" -eq 1 ]
  [[ "$output" == *'"id":"ok1"'* ]]
}

@test "O02 prioridad: con las dos variables, session_id sale de CLAUDE_SESSION_ID" {
  CLAUDE_SESSION_ID="c1a2u3d4e5" OPENCODE_SESSION_ID="0a0b0c0d0e" \
    run bash "$EMIT" agent.started agent_name=x
  [ "$status" -eq 0 ]
  run jq -e '.session_id == "c1a2u3d4"' "$SAVIA_TELEMETRY_FILE"
  [ "$status" -eq 0 ]
}

@test "O01/O03 respaldo: sin CLAUDE_SESSION_ID (ausente o vacío) session_id sale de OPENCODE_SESSION_ID" {
  env -u CLAUDE_SESSION_ID OPENCODE_SESSION_ID="0a0b0c0d0e" \
    bash "$EMIT" agent.started agent_name=x
  run jq -e '.session_id == "0a0b0c0d"' "$SAVIA_TELEMETRY_FILE"
  [ "$status" -eq 0 ]
  export SAVIA_TELEMETRY_FILE="$BATS_TEST_TMPDIR/telemetry-vacio.jsonl"
  CLAUDE_SESSION_ID="" OPENCODE_SESSION_ID="0a0b0c0d0e" \
    bash "$EMIT" agent.started agent_name=x
  run jq -e '.session_id == "0a0b0c0d"' "$SAVIA_TELEMETRY_FILE"
  [ "$status" -eq 0 ]
}

# Mata el mutante T09 (guarda sin comillas): con PATH vacío cualquier fork
# (savia-env.sh, jq) falla o ensucia la salida; la guarda textual debe salir antes.
@test "T09 sin forks: un comando que solo cita hook_event_name sin comillas sale sin forkear" {
  run env -i PATH="$EMPTY_BIN" HOME="$BATS_TEST_TMPDIR" \
    CLAUDE_PROJECT_DIR="$TEST_REPO" \
    "$BASH_BIN" "$HOOK" \
    <<<'{"tool_name":"Bash","tool_input":{"command":"grep -n hook_event_name f"}}'
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$TEST_REPO/output" ]
}
