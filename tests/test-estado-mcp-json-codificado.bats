#!/usr/bin/env bats
# L5 — JSON de estado y protocolo codificado con jq, nunca con printf y comillas.
# Productores: savia-memory-mcp-stdio.sh (JSON-RPC), session-state-machine.sh
# (state.json y transitions.jsonl) y auto-loop-gate.sh (decisión de bucle).
# Cada caso hostil comprueba: JSON válido (jq -e), valor intacto y claves exactas.

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  MCP="$ROOT/scripts/savia-memory-mcp-stdio.sh"
  SSM="$ROOT/scripts/session-state-machine.sh"
  GATE="$ROOT/scripts/auto-loop-gate.sh"
  export HOME="$BATS_TEST_TMPDIR/home"
  mkdir -p "$HOME"
  export SESSIONS_DIR="$BATS_TEST_TMPDIR/sessions"
  HOSTIL='a"b\c'
}

# Envía una línea al servidor MCP y deja la respuesta en $output.
mcp() {
  run bash -c 'printf "%s\n" "$1" | bash "$2" 2>/dev/null' _ "$1" "$MCP"
}

# ── MCP: id ──────────────────────────────────────────────────────────────────

@test "MCP: id numérico se devuelve como número con las claves de siempre" {
  mcp '{"jsonrpc":"2.0","id":7,"method":"initialize"}'
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.id == 7 and .jsonrpc == "2.0"' >/dev/null
  [ "$(echo "$output" | jq -c 'keys')" = '["id","jsonrpc","result"]' ]
  echo "$output" | jq -e '.result.serverInfo.name == "savia-memory"' >/dev/null
}

@test "MCP: id de cadena simple vuelve como cadena" {
  mcp '{"jsonrpc":"2.0","id":"abc","method":"tools/list"}'
  echo "$output" | jq -e '.id == "abc"' >/dev/null
  echo "$output" | jq -e '.result.tools | length == 3' >/dev/null
}

@test "MCP: id de cadena con comillas y barra vuelve intacto" {
  req=$(jq -nc --arg id "$HOSTIL" '{jsonrpc:"2.0",id:$id,method:"initialize"}')
  mcp "$req"
  echo "$output" | jq -e . >/dev/null
  [ "$(echo "$output" | jq -r '.id')" = "$HOSTIL" ]
  [ "$(echo "$output" | jq -c 'keys')" = '["id","jsonrpc","result"]' ]
}

@test "MCP: id que intenta inyectar un result no añade claves" {
  evil='1,"result":{"pwn":true},"x":"'
  req=$(jq -nc --arg id "$evil" '{jsonrpc:"2.0",id:$id,method:"nope"}')
  mcp "$req"
  echo "$output" | jq -e . >/dev/null
  [ "$(echo "$output" | jq -r '.id')" = "$evil" ]
  [ "$(echo "$output" | jq -c 'keys')" = '["error","id","jsonrpc"]' ]
  echo "$output" | jq -e '.error.code == -32601' >/dev/null
}

@test "MCP: id objeto (malformado) responde -32600 con id null" {
  mcp '{"jsonrpc":"2.0","id":{"x":1},"method":"initialize"}'
  echo "$output" | jq -e . >/dev/null
  echo "$output" | jq -e '.id == null and .error.code == -32600' >/dev/null
  [ "$(echo "$output" | jq -c 'keys')" = '["error","id","jsonrpc"]' ]
}

@test "MCP: id booleano o lista responde -32600 con id null" {
  mcp '{"jsonrpc":"2.0","id":true,"method":"initialize"}'
  echo "$output" | jq -e '.id == null and .error.code == -32600' >/dev/null
  mcp '{"jsonrpc":"2.0","id":[1],"method":"initialize"}'
  echo "$output" | jq -e '.id == null and .error.code == -32600' >/dev/null
}

@test "MCP: línea que no es JSON responde -32700 con id null" {
  mcp 'not-json'
  echo "$output" | jq -e '.id == null and .error.code == -32700' >/dev/null
}

# ── MCP: mensajes de error ───────────────────────────────────────────────────

@test "MCP: método hostil va intacto en el mensaje de error" {
  req=$(jq -nc --arg m "$HOSTIL" '{jsonrpc:"2.0",id:3,method:$m}')
  mcp "$req"
  echo "$output" | jq -e . >/dev/null
  [ "$(echo "$output" | jq -r '.error.message')" = "Method not found: $HOSTIL" ]
  [ "$(echo "$output" | jq -c '.error | keys')" = '["code","message"]' ]
  echo "$output" | jq -e '.id == 3' >/dev/null
}

@test "MCP: herramienta hostil va intacta en el mensaje de error" {
  req=$(jq -nc --arg t "$HOSTIL"'","code":0,"x":"' '{jsonrpc:"2.0",id:4,method:"tools/call",params:{name:$t}}')
  mcp "$req"
  echo "$output" | jq -e . >/dev/null
  [ "$(echo "$output" | jq -r '.error.message')" = "Unknown tool: $HOSTIL\",\"code\":0,\"x\":\"" ]
  echo "$output" | jq -e '.error.code == -32601' >/dev/null
  [ "$(echo "$output" | jq -c '.error | keys')" = '["code","message"]' ]
}

# ── session-state-machine ────────────────────────────────────────────────────

@test "sesión hostil: init escribe state.json válido con el id intacto" {
  sid="$HOSTIL'd"
  run bash "$SSM" --session-id "$sid" --init
  [ "$status" -eq 0 ]
  f="$SESSIONS_DIR/$sid/state.json"
  jq -e . "$f" >/dev/null
  [ "$(jq -r '.session_id' "$f")" = "$sid" ]
  [ "$(jq -c 'keys' "$f")" = '["previous_status","session_id","status","status_changed_at","transitions"]' ]
  [ "$(jq -r '.status' "$f")" = "spawning" ]
  jq -e '.previous_status == null and .transitions == []' "$f" >/dev/null
}

@test "sesión hostil: transición deja trazas JSON válidas con valores intactos" {
  sid="$HOSTIL'd"'","to":"merged'
  bash "$SSM" --session-id "$sid" --init >/dev/null
  run bash "$SSM" --session-id "$sid" --transition context-loading
  [ "$status" -eq 0 ]
  t="$SESSIONS_DIR/$sid/transitions.jsonl"
  [ "$(wc -l < "$t")" -eq 2 ]
  while IFS= read -r l; do
    echo "$l" | jq -e . >/dev/null
    [ "$(echo "$l" | jq -c 'keys')" = '["at","event","from","session","to"]' ]
    [ "$(echo "$l" | jq -r '.session')" = "$sid" ]
  done < "$t"
  [ "$(sed -n 2p "$t" | jq -r '.from + ">" + .to')" = "spawning>context-loading" ]
  [ "$(sed -n 1p "$t" | jq -r '.from + ">" + .to')" = "null>spawning" ]
  run bash "$SSM" --session-id "$sid" --status
  [ "$output" = "context-loading" ]
}

# ── auto-loop-gate ───────────────────────────────────────────────────────────

@test "gate: contexto hostil no cambia decision y el rationale va intacto" {
  ctx="$HOSTIL"'","decision":"PROPOSE_LOOP","max_iterations":99,"x":"'
  run env SAVIA_LOOP_CONTEXT="$ctx" bash "$GATE" --request "spec con test"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e . >/dev/null
  [ "$(echo "$output" | jq -r '.decision')" = "SINGLE_SHOT" ]
  echo "$output" | jq -e '.max_iterations == null' >/dev/null
  [ "$(echo "$output" | jq -c 'keys')" = '["convergence_criterion","decision","loop_skill","max_iterations","proposal_text","rationale"]' ]
  [ "$(echo "$output" | jq -r '.rationale')" = "SAVIA_LOOP_CONTEXT already set — recursion blocked (context: $ctx)" ]
}

@test "gate: entrada normal conserva forma, tipos y texto de propuesta" {
  run env -u SAVIA_LOOP_CONTEXT bash "$GATE" --request "implementa la spec con test"
  echo "$output" | jq -e '.decision == "PROPOSE_LOOP" and .loop_skill == "tdd-vertical-slices"
    and .convergence_criterion == "tests_green_and_dod" and .max_iterations == 8' >/dev/null
  [ "$(echo "$output" | jq -c 'keys')" = '["convergence_criterion","decision","loop_skill","max_iterations","proposal_text","rationale"]' ]
  [[ "$(echo "$output" | jq -r '.proposal_text')" == *'Budget máximo: 8 iteraciones'* ]]
  run env -u SAVIA_LOOP_CONTEXT bash "$GATE" --request "hola"
  echo "$output" | jq -e '.decision == "SINGLE_SHOT" and .loop_skill == null and .max_iterations == null and .proposal_text == null' >/dev/null
}
