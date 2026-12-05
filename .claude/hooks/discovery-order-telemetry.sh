#!/usr/bin/env bash
set -uo pipefail
# discovery-order-telemetry.sh — SE-336 S3: telemetría del orden de
# descubrimiento (SE-335) por turno.
#
# PostToolUse `.*` async (shadow). Registra por turno qué herramientas se
# usaron primero para resolver preguntas de conocimiento y si el orden
# respetó la regla: cúpulas → memoria → grafo de código → grep.
#
#   order_ok=true  → ningún grep/glob/read antes de la primera herramienta
#                    de conocimiento (vault_* de consulta, memory-store recall,
#                    search_graph|trace_path|codegraph_explore|get_code_snippet)
#                    en un turno con pregunta.
#   order_ok=false → hubo grep/glob/read ANTES de la herramienta de conocimiento.
#   order_ok=na    → turno no-cognitivo (solo escritura/ejecución) — no penaliza.
#
# Nombres: se clasifican sin distinguir mayúsculas (Claude Code emite Grep,
# Glob, Read, Bash y mcp__savia-vaults__vault_*; OpenCode, en minúscula).
# Bash se etiqueta según su comando: «Bash:grep», «Bash:rg», «Bash:find»,
# «Bash:git-grep» (búsqueda en ficheros, distinta de la herramienta Grep),
# «Bash:memory-recall» (conocimiento) o «Bash» (ejecución).
# vault_write, vault_rag_sync y vault_index escriben o reindexan: no cierran turno.
#
# RN-04: guarda query_hash, nunca el prompt completo ni el comando. Nunca
# bloquea (shadow). Master switch: SAVIA_DISCOVERY_TELEMETRY=off.
# Estado por sesión en TMPDIR: acumula la secuencia de tools del turno actual
# y consolida una línea JSONL por turno (al llegar la 1ª tool de conocimiento
# o al agotarse la ventana de 12 tools).

MASTER_SWITCH="${SAVIA_DISCOVERY_TELEMETRY:-on}"
LOG_DIR="${SAVIA_DISCOVERY_TELEMETRY_LOG_DIR:-$(pwd)/output/learning-loop}"
MAX_TOOLS="${SAVIA_DISCOVERY_TELEMETRY_MAX_TOOLS:-12}"

[[ "$MASTER_SWITCH" == "off" ]] && exit 0

INPUT=$(cat)

TOOL_NAME=$(echo "$INPUT" | jq -r '.tool_name // empty' 2>/dev/null)
SESSION_ID=$(echo "$INPUT" | jq -r '.session_id // "unknown"' 2>/dev/null)
[[ -z "$TOOL_NAME" ]] && exit 0

# prompt del turno (solo para hash — RN-04)
PROMPT_TEXT=$(echo "$INPUT" | jq -r '.prompt_text // .content // empty' 2>/dev/null | head -c 2000)

STATE_FILE="${TMPDIR:-/tmp}/discovery-order-${SESSION_ID}.state"

# ── Etiqueta de Bash según su comando ────────────────────────────────────────
# Devuelve la herramienta de búsqueda que arranca algún tramo del comando
# (grep, rg, find, git-grep…) o vacío. El comando nunca se registra.
# Salta asignaciones VAR=…, envoltorios (sudo, command, time, env, nice,
# nohup, exec, stdbuf, ionice, timeout, xargs) con sus opciones, y entra en
# «bash|sh|zsh|dash -c "…"». Las comillas se tratan como separadores.
bash_search_label() {
  local cmd="$1" seg w raw wrap pend i n
  local -a ws
  cmd=${cmd//&&/$'\n'}; cmd=${cmd//||/$'\n'}; cmd=${cmd//|/$'\n'}
  cmd=${cmd//;/$'\n'};  cmd=${cmd//&/$'\n'};  cmd=${cmd//(/$'\n'}
  cmd=${cmd//)/$'\n'};  cmd=${cmd//\`/$'\n'}
  cmd=${cmd//\"/ };     cmd=${cmd//\'/ }
  while IFS= read -r seg; do
    ws=(); read -ra ws <<< "$seg"
    n=${#ws[@]}; i=0; wrap=""; pend=0
    while (( i < n )); do
      raw="${ws[i]}"; w="${raw##*/}"; i=$((i + 1))
      [[ "$raw" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]] && continue
      if [[ -n "$wrap" && "$w" == -* ]]; then
        case "$wrap:$w" in
          command:-v|command:-V) break ;;
          sudo:-[ugCDhprtU]|nice:-n|env:-[uCS]|time:-[fo]|timeout:-[sk]|\
          ionice:-[cnp]|stdbuf:-[ioe]|xargs:-[nPLsdEIa]) i=$((i + 1)) ;;
        esac
        continue
      fi
      if (( pend )); then pend=0; continue; fi
      case "$w" in
        sudo|command|time|env|nice|nohup|exec|stdbuf|ionice|xargs) wrap="$w"; continue ;;
        timeout) wrap="$w"; pend=1; continue ;;
        bash|sh|zsh|dash)
          [[ " ${ws[*]:i} " =~ \ -[a-z]*c[a-z]*\  ]] || break
          wrap="$w"; continue ;;
        grep|egrep|fgrep|rg|ag|ack|find) printf '%s' "$w"; return 0 ;;
        git) [[ "${ws[i]:-}" == "grep" ]] && { printf 'git-grep'; return 0; }; break ;;
        *) break ;;
      esac
    done
  done <<< "$cmd"
  return 0
}

LABEL="$TOOL_NAME"
if [[ "${TOOL_NAME,,}" == "bash" ]]; then
  BASH_CMD=$(echo "$INPUT" | jq -r '.tool_input.command // empty' 2>/dev/null)
  if [[ "$BASH_CMD" =~ memory-store(\.sh)?[[:space:]]+recall ]]; then
    LABEL="${TOOL_NAME}:memory-recall"
  else
    SEARCH=$(bash_search_label "$BASH_CMD")
    [[ -n "$SEARCH" ]] && LABEL="${TOOL_NAME}:${SEARCH}"
  fi
fi

# ── Clasificación de herramienta (sin distinguir mayúsculas) ────────────────
is_knowledge_tool() {
  case "${1,,}" in
    *vault_write*|*vault_rag_sync*|*vault_index*) return 1 ;;
    *vault_*|\
    bash:memory-recall|*memory-store*recall*|*memory-store.sh*|\
    *search_graph*|*trace_path*|*codegraph_explore*|*get_code_snippet*) return 0 ;;
    *) return 1 ;;
  esac
}
is_filesearch_tool() {
  case "${1,,}" in
    grep|glob|read|find|\
    bash:grep|bash:egrep|bash:fgrep|bash:rg|bash:ag|bash:ack|bash:find|bash:git-grep) return 0 ;;
    *) return 1 ;;
  esac
}

# ── Estado del turno ─────────────────────────────────────────────────────────
SEQUENCE=""
COUNT=0
if [[ -f "$STATE_FILE" ]]; then
  SEQUENCE=$(head -1 "$STATE_FILE")
  COUNT=$(tail -1 "$STATE_FILE")
  # El estado vive en $TMPDIR o /tmp: solo un entero entra en (( )).
  [[ "$COUNT" =~ ^[0-9]{1,9}$ ]] || { SEQUENCE=""; COUNT=0; }
fi
[[ "$MAX_TOOLS" =~ ^[0-9]{1,9}$ ]] || MAX_TOOLS=12

# ventana: al superar MAX_TOOLS sin herramienta de conocimiento, consolida na
if (( COUNT >= MAX_TOOLS )); then
  SEQUENCE=""
  COUNT=0
fi

NEWSEQ="${SEQUENCE}${LABEL},"
SEQUENCE="$NEWSEQ"
COUNT=$((COUNT + 1))
printf '%s\n%s\n' "$SEQUENCE" "$COUNT" > "$STATE_FILE"

# ── Consolidación de línea por turno ─────────────────────────────────────────
emit() {
  local order_ok="$1"
  mkdir -p "$LOG_DIR"
  local qh
  qh=$(printf '%s' "$PROMPT_TEXT" | sha256sum | cut -c1-16)
  printf '{"ts":"%s","query_hash":"%s","first_tools":"%s","order_ok":"%s"}\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$qh" "${SEQUENCE%,}" "$order_ok" \
    >> "$LOG_DIR/discovery-order.jsonl"
  rm -f "$STATE_FILE"
}

if is_knowledge_tool "$LABEL"; then
  # ¿hubo filesearch antes en este turno?
  EARLY_FS=false
  IFS=',' read -ra TOOLS <<< "${SEQUENCE%,}"
  for t in "${TOOLS[@]}"; do
    [[ -z "$t" ]] && continue
    is_filesearch_tool "$t" && EARLY_FS=true && break
  done
  if [[ "$EARLY_FS" == "true" ]]; then
    emit "false"
  else
    emit "true"
  fi
  exit 0
fi

if is_filesearch_tool "$LABEL"; then
  # si el turno ya acumuló ≥3 filesearch sin knowledge, consolida false
  FS_COUNT=0
  IFS=',' read -ra TOOLS <<< "${SEQUENCE%,}"
  for t in "${TOOLS[@]}"; do
    [[ -z "$t" ]] && continue
    is_filesearch_tool "$t" && FS_COUNT=$((FS_COUNT+1))
  done
  if (( FS_COUNT >= 3 )); then
    emit "false"
  fi
  exit 0
fi

exit 0
