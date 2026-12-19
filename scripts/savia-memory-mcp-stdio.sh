#!/usr/bin/env bash
# SPEC-141 · savia-memory MCP stdio wrapper
# Implements MCP protocol (JSON-RPC 2.0 over stdio) for savia-memory tools.
#
# Exposed tools:
#   - memory_recall(query: string, limit?: int)
#   - memory_save(content: string, tags?: string[])
#   - memory_stats()
#
# Minimal implementation: handles initialize, tools/list, tools/call.
# Delegates to scripts/memory-store.sh.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MEMORY_STORE="$SCRIPT_DIR/memory-store.sh"

if [[ ! -x "$MEMORY_STORE" ]]; then
  # SE-388 B: errores de protocolo => stdout (framing); diagnóstico => stderr
  echo "memory-store.sh not executable" >&2
  echo '{"jsonrpc":"2.0","id":null,"error":{"code":-32603,"message":"memory-store.sh not executable"}}'
  exit 1
fi

# JSON-RPC response helpers. L5: el JSON se arma con jq; $id llega ya
# validado y codificado como JSON (número, cadena o null) desde el bucle.
respond() {
  local id="$1" result="$2"
  # SE-388 B: compacto y validado — un mensaje JSON por línea en stdout
  local compact
  compact=$(printf '%s' "$result" | jq -c . 2>/dev/null) || compact='{"content":[{"type":"text","text":"serialization-error"}]}'
  jq -cn --argjson id "$id" --argjson result "$compact" \
    '{jsonrpc:"2.0",id:$id,result:$result}'
}

respond_error() {
  local id="$1" code="$2" msg="$3"
  jq -cn --argjson id "$id" --argjson code "$code" --arg message "$msg" \
    '{jsonrpc:"2.0",id:$id,error:{code:$code,message:$message}}'
}

TOOLS_LIST='[
  {"name":"memory_recall","description":"Recall memories matching query","inputSchema":{"type":"object","properties":{"query":{"type":"string"},"limit":{"type":"integer","default":5}},"required":["query"]}},
  {"name":"memory_save","description":"Save a memory entry","inputSchema":{"type":"object","properties":{"content":{"type":"string"},"tags":{"type":"array","items":{"type":"string"}}},"required":["content"]}},
  {"name":"memory_stats","description":"Return memory store statistics","inputSchema":{"type":"object","properties":{}}}
]'

handle_tools_call() {
  local id="$1" tool="$2" args="$3"
  local output=""
  case "$tool" in
    memory_recall)
      local query limit
      query=$(printf '%s' "$args" | jq -r '.query // ""')
      limit=$(printf '%s' "$args" | jq -r '.limit // 5')
      output=$("$MEMORY_STORE" recall "$query" 2> >(cat >&2) | head -n "$limit" || true)
      ;;
    memory_save)
      local content
      content=$(printf '%s' "$args" | jq -r '.content // ""')
      # El rechazo de memory-store se propaga al cliente MCP (isError), no se oculta.
      if ! output=$("$MEMORY_STORE" save "$content" 2>&1); then
        respond "$id" "$(printf '%s' "$output" | jq -Rs '{content:[{type:"text",text:("memory_save rechazado: " + .)}],isError:true}')"
        return
      fi
      ;;
    memory_stats)
      local db="$HOME/.savia/memory-two-speed.db" derived="unknown"
      if [[ -f "$db" ]]; then
        derived=$(python3 -c "
import sqlite3,sys
try:
    c=sqlite3.connect(sys.argv[1])
    n=0
    for t in [r[0] for r in c.execute(\"SELECT name FROM sqlite_master WHERE type='table'\")]:
        n+=c.execute(f'SELECT count(*) FROM {t}').fetchone()[0]
    print(n)
except Exception: print('unknown')" "$db" 2>/dev/null)
      fi
      output=$("$MEMORY_STORE" stats 2> >(cat >&2) || true)
      output="$output
derived_entries_from_canonical_source: $derived
invariant: reported==derivable_from_canonical"
      ;;
    *)
      respond_error "$id" -32601 "Unknown tool: $tool"
      return
      ;;
  esac
  local content_json
  content_json=$(printf '%s' "$output" | jq -Rs '{content:[{type:"text",text:.}]}')
  respond "$id" "$content_json"
}

# Main loop: read JSON-RPC requests from stdin
while IFS= read -r line; do
  [[ -z "$line" ]] && continue
  # JSON-RPC 2.0: una línea = un objeto; si no es JSON, -32700 con id null.
  if ! req=$(printf '%s' "$line" | jq -cs '.' 2>/dev/null); then
    respond_error null -32700 "Parse error"
    continue
  fi
  if [[ "$(printf '%s' "$req" | jq -r 'length == 1 and (.[0] | type) == "object"')" != "true" ]]; then
    respond_error null -32600 "Invalid Request"
    continue
  fi
  line=$(printf '%s' "$req" | jq -c '.[0]')
  # id: cadena, número o null (JSON-RPC 2.0); cualquier otro tipo => -32600
  # con id null. Sin id se conserva el 0 heredado. Se guarda ya codificado.
  case "$(printf '%s' "$line" | jq -r 'if has("id") then (.id | type) else "absent" end')" in
    number|string|null) id=$(printf '%s' "$line" | jq -c '.id') ;;
    absent) id=0 ;;
    *) respond_error null -32600 "Invalid Request: id must be string, number or null"; continue ;;
  esac
  method=$(printf '%s' "$line" | jq -r '.method // ""')

  case "$method" in
    initialize)
      respond "$id" '{"protocolVersion":"2024-11-05","capabilities":{"tools":{}},"serverInfo":{"name":"savia-memory","version":"1.0.0"}}'
      ;;
    tools/list)
      respond "$id" "$(jq -cn --argjson tools "$TOOLS_LIST" '{tools:$tools}')"
      ;;
    tools/call)
      tool=$(printf '%s' "$line" | jq -r '.params.name // ""')
      args=$(printf '%s' "$line" | jq -c '.params.arguments // {}')
      handle_tools_call "$id" "$tool" "$args"
      ;;
    notifications/initialized|notifications/*)
      : # silent ack
      ;;
    *)
      respond_error "$id" -32601 "Method not found: $method"
      ;;
  esac
done
