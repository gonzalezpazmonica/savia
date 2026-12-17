#!/bin/bash
# acm-turn-id.sh — identidad de turno para el marcador ACM (SE-063, aud13).
# acm_turn_id <json-stdin-del-hook>  →  imprime el ID de turno; vacío si no hay identidad fiable.
# Prioridad: CLAUDE_TURN_ID explícito; si no, session_id (JSON o CLAUDE_SESSION_ID) + uuid del
# último prompt real de la persona en el transcript (un turno nuevo cambia el uuid, así que el
# marcador de un turno no vale para el siguiente). Sin sesión: vacío (nunca "default" compartido).
acm_turn_id() {
  local input="${1:-}" sid tpath last
  if [[ -n "${CLAUDE_TURN_ID:-}" ]]; then printf '%s' "$CLAUDE_TURN_ID"; return 0; fi
  sid=$(printf '%s' "$input" | jq -r '.session_id // empty | strings' 2>/dev/null)
  [[ -z "$sid" ]] && sid="${CLAUDE_SESSION_ID:-}"
  [[ -z "$sid" ]] && return 0
  tpath=$(printf '%s' "$input" | jq -r '.transcript_path // empty | strings' 2>/dev/null)
  last=""
  if [[ -n "$tpath" && -r "$tpath" ]]; then
    last=$(tail -n 500 "$tpath" 2>/dev/null | tac | jq -r 'select(.type=="user" and ((.message.content|type)=="string" or ((.message.content|type)=="array" and all(.message.content[]?; .type!="tool_result")))) | .uuid // empty' 2>/dev/null | head -n 1)
  fi
  # ID seguro para nombre de directorio
  printf '%s' "${sid}${last:+-$last}" | tr -c 'A-Za-z0-9._-' '_'
}
