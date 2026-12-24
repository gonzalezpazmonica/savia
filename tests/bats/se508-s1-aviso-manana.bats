#!/usr/bin/env bats
# SE-508 escena 2 — lo bloqueado sin nadie delante llega al aviso de la mañana (Pulse, fuente PENDIENTE_MANANA).
# La batería vive en projects/pulse/tests/test_efectos.py (stdlib); aquí se ejecuta y se comprueba de extremo
# a extremo: hook real → registro de decisiones → `pulse latido` → `pulse inbox`.

REPO_ROOT="$(cd "$(dirname "$BATS_TEST_FILENAME")/../.." && pwd)"
PULSE="$REPO_ROOT/projects/pulse/bin/pulse"
HOOK="$REPO_ROOT/.claude/hooks/mcp-effect-guard.sh"

setup() {
  export PULSE_DATA_DIR="$BATS_TEST_TMPDIR/datos/pulse"
  WS="$BATS_TEST_TMPDIR/ws"
  mkdir -p "$WS/config"
  cp "$REPO_ROOT/config/mcp-effect-catalog.yaml" "$WS/config/"
  export PULSE_EFECTOS_REGISTRO="$WS/output/mcp-effect-guard/decisions.jsonl"
}

hook_merge() {  # $@: variables de entorno extra
  printf '%s' '{"tool_name":"mcp__github__merge_pull_request","tool_input":{}}' |
    env -u SAVIA_RUN_ID -u SAVIA_AUTONOMOUS_RUN CLAUDE_PROJECT_DIR="$WS" "$@" bash "$HOOK"
}

@test "batería unittest del aviso de la mañana en verde" {
  run python3 -I "$REPO_ROOT/projects/pulse/tests/test_efectos.py"
  [ "$status" -eq 0 ]
  [[ "$output" == *"OK"* ]]
}

@test "escena 2: merge por MCP sin persona → rechazado y visible en el inbox tras la pasada" {
  run hook_merge SAVIA_AUTONOMOUS_RUN=1
  [[ "$output" == *'"permissionDecision": "deny"'* ]]
  run "$PULSE" latido --pasada 1
  [ "$status" -eq 0 ]
  run "$PULSE" inbox
  [[ "$output" == *"se bloqueó un merge por MCP; los merges van con grant"* ]]
}

@test "negativo: con persona delante el rechazo no genera aviso de la mañana" {
  run hook_merge
  [[ "$output" == *'"permissionDecision": "deny"'* ]]
  run "$PULSE" latido --pasada 1
  [ "$status" -eq 0 ]
  run "$PULSE" inbox
  [[ "$output" != *"merge"* ]]
}
