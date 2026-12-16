#!/usr/bin/env bats

setup() {
  ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  WS="$BATS_TEST_TMPDIR/ws"
  mkdir -p "$WS/output" "$WS/bin"
  export SAVIA_WORKSPACE_DIR="$WS"
}

@test "compresion conserva cada linea critica ante resumen engañoso" {
  printf '#!/bin/sh\necho resumen correcto\n' > "$WS/bin/claude"
  chmod +x "$WS/bin/claude"
  export PATH="$WS/bin:$PATH" SDD_COMPRESS_AGENT_OUTPUT=true
  cd "$WS"
  payload=$(printf 'texto %.0s' {1..200})$'\nVERDICT: HOLD\nERROR: detalle\nFAIL: rechazo\nBLOQUEADO: motivo'
  run bash "$ROOT/.claude/hooks/compress-agent-output.sh" <<< "$payload"
  [ "$status" -eq 0 ]
  [[ "$output" == *'VERDICT: HOLD'* ]]
  [[ "$output" == *'ERROR: detalle'* ]]
  [[ "$output" == *'FAIL: rechazo'* ]]
  [[ "$output" == *'BLOQUEADO: motivo'* ]]
}

@test "compresion devuelve original si falla el modelo" {
  printf '#!/bin/sh\nexit 1\n' > "$WS/bin/claude"
  chmod +x "$WS/bin/claude"
  export PATH="$WS/bin:$PATH" SDD_COMPRESS_AGENT_OUTPUT=true
  cd "$WS"
  payload=$(printf 'texto %.0s' {1..200})
  run bash "$ROOT/.claude/hooks/compress-agent-output.sh" <<< "$payload"
  [ "$status" -eq 0 ]
  [[ "$output" == *"$payload"* ]]
}

@test "grafo malformado bloquea Task sin publicar filtro valido" {
  for graph in '{"agents":"malformed"}' '{"agents":{"architect":"file"}}' '{"agents":{"architect":[1]}}' '{'; do
    printf '%s' "$graph" > "$WS/output/context-audience-graph.json"
    run bash "$ROOT/.claude/hooks/subagent-audience-filter.sh" <<< '{"tool_name":"Task","tool_input":{"subagent_type":"architect"}}'
    [ "$status" -eq 2 ]
    [[ "$output" == *'graph'* ]]
    [ ! -s "$WS/output/audience-filter.jsonl" ]
  done
}
