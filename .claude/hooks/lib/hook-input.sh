#!/usr/bin/env bash
# hook-input.sh — extracción de tool_input.command sin fallo abierto (SE-453 S2).
#
#   hook_extract_command "$INPUT"  → rellena HOOK_COMMAND; devuelve 0 si evaluó, 2 si no pudo.
# Con jq: igual que `jq -r '.tool_input.command // empty'`. Sin jq: parseo con grep/sed.
# Si la entrada menciona "command" y no se logra extraer, devuelve 2 (nunca un 0 sin evaluar).
#   hook_unmeasured_exit <hook>   → registra «no medido» y sale 0 (hooks sin blocking sin jq).

_HOOK_INPUT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

hook_extract_command() {
  local input="$1" raw
  HOOK_COMMAND=""
  [[ -z "$input" ]] && return 0
  local trimmed="${input#"${input%%[![:space:]]*}"}"
  if command -v jq &>/dev/null; then
    if HOOK_COMMAND=$(jq -r '.tool_input.command // empty' <<<"$input" 2>/dev/null); then
      # Bash sin command string (ausente, null, número…) no es evaluable: fallo cerrado, no «sin comando».
      if jq -e '.tool_name == "Bash" and ((.tool_input.command | type) != "string")' <<<"$input" >/dev/null 2>&1; then
        HOOK_COMMAND=""
        echo "BLOQUEADO: Bash sin tool_input.command de tipo texto; no se puede evaluar." >&2
        return 2
      fi
      # command presente con tipo no string (array, objeto, número, booleano) en cualquier herramienta: fallo cerrado.
      # Ausente o null sigue siendo 0 fuera de Bash: Write, Read… no llevan command.
      local _ctype
      _ctype=$(jq -r '.tool_input.command | type' <<<"$input" 2>/dev/null) || _ctype=""
      if [[ "$_ctype" != "string" && "$_ctype" != "null" ]]; then
        HOOK_COMMAND=""
        echo "BLOQUEADO: tool_input.command no es una cadena; no se puede evaluar." >&2
        return 2
      fi
      return 0
    fi
    HOOK_COMMAND=""
    # Parece JSON pero no se puede leer (truncado, malformado): fallo cerrado. Texto plano: nada que evaluar.
    if [[ "$trimmed" == \{* || "$trimmed" == \[* ]]; then
      echo "BLOQUEADO: entrada del hook malformada; no se puede evaluar." >&2
      return 2
    fi
    return 0
  fi
  # Sin jq no se decodifican los escapes \uXXXX con fidelidad: si aparecen, no se puede evaluar.
  if [[ "$input" == *'\u'* && "$input" == *'"command"'* ]]; then
    echo "BLOQUEADO: sin jq no se puede decodificar la orden (instala jq)." >&2
    return 2
  fi
  raw=$(grep -oE '"command"[[:space:]]*:[[:space:]]*"([^"\\]|\\.)*"' <<<"$input" | head -1)
  if [[ -z "$raw" ]]; then
    if [[ "$input" == *'"command"'* ]]; then
      echo "BLOQUEADO: sin jq no se puede evaluar el comando (instala jq)." >&2
      return 2
    fi
    if grep -qE '"tool_name"[[:space:]]*:[[:space:]]*"Bash"' <<<"$input"; then
      echo "BLOQUEADO: Bash sin tool_input.command evaluable (instala jq)." >&2
      return 2
    fi
    return 0
  fi
  raw="${raw#*:}"
  raw="${raw#"${raw%%[![:space:]]*}"}"
  raw="${raw#\"}"; raw="${raw%\"}"
  HOOK_COMMAND=$(printf '%s' "$raw" | sed -e 's/\\\\/\x01/g' -e 's/\\"/"/g' -e 's/\\\//\//g' -e 's/\\n/\n/g' -e 's/\\t/\t/g' -e 's/\x01/\\/g')
  return 0
}

# Registra sin salir: para filtros que deben devolver la entrada intacta y ramas sin jq de un hook.
hook_unmeasured_record() {
  local hook="$1"
  # shellcheck source=/dev/null
  source "$_HOOK_INPUT_DIR/gate-result.sh" 2>/dev/null \
    && GATE_UNMEASURED_ROOT="${CLAUDE_PROJECT_DIR:-$(cd "$_HOOK_INPUT_DIR/../../.." && pwd)}" gate_unmeasured_record "$hook" missing_tool
  return 0
}

hook_unmeasured_exit() {
  hook_unmeasured_record "$1"
  exit 0
}

# Inicio de una orden real dentro de una línea de shell: principio, separador (; & | `), subshell ( o $(,
# o el argumento de `sh -c`/`bash -c`/`eval`; seguido de prefijos que no cambian la orden (VAR=x, env,
# command, sudo, doas, nohup, time, exec, xargs, nice, ionice, stdbuf, setsid, timeout N…, con sus
# opciones —`sudo -u root`, `env -u X`—, y las palabras then, do, else, if, elif, while, until, !, {).
# Una mención dentro de un mensaje, un echo o un grep no queda anclada.
HOOK_CMD_AT='(^|[;&|(`]|\$\(|(^|[^[:alnum:]_])((ba|z|da|k)?sh([[:space:]]+-[A-Za-z]+)*[[:space:]]+-[A-Za-z]*c|eval)[[:space:]]+["'"'"']?)[[:space:]]*(([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*|(env|command|sudo|doas|nohup|time|exec|xargs|nice|ionice|stdbuf|setsid|timeout)([[:space:]]+-[^[:space:]]+([[:space:]]+[^-[:space:]][^[:space:]]*)?)*|[0-9][0-9.]*[smhd]?|then|do|else|if|elif|while|until|!|\{)[[:space:]]+)*'

# Inicio de una orden git con sus opciones globales, valores entre comillas incluidos (-c user.name="A B").
HOOK_GIT_AT="${HOOK_CMD_AT}"'(\\|[^[:space:]]*/)?git(([[:space:]]+(-C|-c|--git-dir|--work-tree)[[:space:]]*("[^"]*"|'"'"'[^'"'"']*'"'"'|[^-[:space:]][^[:space:]]*("[^"]*"|'"'"'[^'"'"']*'"'"')?[^[:space:]]*))|([[:space:]]+--?[A-Za-z][A-Za-z-]*(=[^[:space:]]+)?))*[[:space:]]+'

# hook_read_command <hook>: lee la entrada (variable de respaldo o stdin) y deja la orden en HOOK_COMMAND.
#   0 → evaluable (HOOK_COMMAND puede ser texto plano si llegó por la variable de respaldo)
#   2 → entrada JSON malformada: el llamador debe bloquear (fallo cerrado)
#   3 → sin entrada: se registra como «no medido» y el llamador decide (los gates de órdenes salen con 0)
hook_read_command() {
  local hook="$1" raw=""
  HOOK_COMMAND=""
  # stdin es la fuente autorizada; la variable solo vale de respaldo si stdin llega vacío (una variable
  # heredada en el entorno no puede sustituir a la entrada real y anular la evaluación).
  if [[ ! -t 0 ]]; then raw=$(timeout 3 cat 2>/dev/null || true); fi
  [[ -z "$raw" ]] && raw="${CLAUDE_TOOL_INPUT:-}"
  if [[ -z "$raw" ]]; then
    # shellcheck source=/dev/null
    source "$_HOOK_INPUT_DIR/gate-result.sh" 2>/dev/null \
      && GATE_UNMEASURED_ROOT="${CLAUDE_PROJECT_DIR:-$(cd "$_HOOK_INPUT_DIR/../../.." && pwd)}" gate_unmeasured_record "$hook" empty_input
    return 3
  fi
  local trimmed="${raw#"${raw%%[![:space:]]*}"}"
  if [[ "$trimmed" == \{* ]]; then
    raw="$trimmed"
    if command -v jq &>/dev/null && ! printf '%s' "$raw" | jq -e . >/dev/null 2>&1; then
      echo "BLOQUEADO [$hook]: entrada del hook malformada; no se puede evaluar." >&2
      return 2
    fi
    hook_extract_command "$raw" || return 2
    return 0
  fi
  HOOK_COMMAND="$raw"
  return 0
}

# hook_read_posttool <hook>: entrada de un hook PostToolUse. Claude Code y OpenCode la entregan como JSON
# por stdin (tool_name, tool_input, tool_response); las variables TOOL_NAME / TOOL_INPUT / TOOL_OUTPUT /
# TOOL_DURATION solo valen de respaldo cuando stdin llega vacío o sin esos campos.
# Rellena HOOK_TOOL_NAME, HOOK_TOOL_INPUT (JSON de tool_input), HOOK_TOOL_OUTPUT (texto de la respuesta),
# HOOK_TOOL_DURATION_MS y HOOK_TOOL_STATUS (success|error). Devuelve siempre 0: un PostToolUse no bloquea.
hook_read_posttool() {
  local raw=""
  HOOK_TOOL_NAME=""; HOOK_TOOL_INPUT=""; HOOK_TOOL_OUTPUT=""; HOOK_TOOL_DURATION_MS=""; HOOK_TOOL_STATUS=""
  if [[ ! -t 0 ]]; then raw=$(timeout 3 cat 2>/dev/null || true); fi
  local trimmed="${raw#"${raw%%[![:space:]]*}"}"
  if [[ "$trimmed" == \{* ]] && command -v jq &>/dev/null && jq -e 'type == "object"' >/dev/null 2>&1 <<<"$trimmed"; then
    HOOK_TOOL_NAME=$(jq -r '.tool_name // empty' <<<"$trimmed" 2>/dev/null) || HOOK_TOOL_NAME=""
    HOOK_TOOL_INPUT=$(jq -c '.tool_input // empty' <<<"$trimmed" 2>/dev/null) || HOOK_TOOL_INPUT=""
    HOOK_TOOL_OUTPUT=$(jq -r '
      (.tool_response // .tool_output // empty)
      | if type == "string" then .
        elif type == "object" then
          ( [ .stdout?, .stderr?, .output?, (.content? | if type == "array" then map(.text? // empty) | join("\n")
                                                         elif type == "string" then . else empty end) ]
            | map(select(type == "string" and . != "")) | join("\n") )
        else empty end' <<<"$trimmed" 2>/dev/null) || HOOK_TOOL_OUTPUT=""
    HOOK_TOOL_DURATION_MS=$(jq -r '(.tool_response? | objects | .totalDurationMs // .duration_ms // empty) // empty' <<<"$trimmed" 2>/dev/null) || HOOK_TOOL_DURATION_MS=""
    HOOK_TOOL_STATUS=$(jq -r 'if (.tool_response? | objects | .is_error // .isError // false) == true then "error" else "success" end' <<<"$trimmed" 2>/dev/null) || HOOK_TOOL_STATUS=""
  fi
  [[ -z "$HOOK_TOOL_NAME" ]] && HOOK_TOOL_NAME="${TOOL_NAME:-}"
  [[ -z "$HOOK_TOOL_INPUT" ]] && HOOK_TOOL_INPUT="${TOOL_INPUT:-}"
  [[ -z "$HOOK_TOOL_OUTPUT" ]] && HOOK_TOOL_OUTPUT="${TOOL_OUTPUT:-}"
  if [[ -z "$HOOK_TOOL_DURATION_MS" && -n "${TOOL_DURATION:-}" ]]; then
    HOOK_TOOL_DURATION_MS=$(( ${TOOL_DURATION//[^0-9]/} * 1000 )) 2>/dev/null || HOOK_TOOL_DURATION_MS=""
  fi
  [[ -z "$HOOK_TOOL_STATUS" ]] && HOOK_TOOL_STATUS="${TOOL_RESULT_STATUS:-success}"
  return 0
}
