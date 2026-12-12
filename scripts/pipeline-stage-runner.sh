#!/usr/bin/env bash
# pipeline-stage-runner.sh — Execute a single pipeline stage
# Usage: ./scripts/pipeline-stage-runner.sh --name NAME --command CMD [--agent AGENT] [--input INPUT] [--timeout SECS] [--output-dir DIR]
# ─────────────────────────────────────────────────────────────────
set -uo pipefail
cat /dev/stdin > /dev/null 2>&1 || true

NAME="" COMMAND="" AGENT="" INPUT="" TIMEOUT=300 OUTPUT_DIR=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --name) NAME="$2"; shift 2 ;;
    --command) COMMAND="$2"; shift 2 ;;
    --agent) AGENT="$2"; shift 2 ;;
    --input) INPUT="$2"; shift 2 ;;
    --timeout) TIMEOUT="$2"; shift 2 ;;
    --output-dir) OUTPUT_DIR="$2"; shift 2 ;;
    *) shift ;;
  esac
done

[ -z "$NAME" ] && { echo "Error: --name required" >&2; exit 1; }
# Nombre seguro: sin separadores, sin . / .. y sin caracteres que rompan rutas o JSON
if [[ ! "$NAME" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || [[ "$NAME" == *..* ]]; then
  echo "Error: invalid stage name: $NAME" >&2; exit 1
fi

# ── Prepare output ──
[ -z "$OUTPUT_DIR" ] && OUTPUT_DIR="output/pipeline-runs/$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUTPUT_DIR" 2>/dev/null || true
STAGE_LOG="$OUTPUT_DIR/stage-${NAME}.log"
STAGE_RESULT="$OUTPUT_DIR/stage-${NAME}.json"

START_TS=$(date +%s)
STATUS="success"
EXIT_CODE=0

echo "=== Stage: $NAME ===" > "$STAGE_LOG"
echo "Started: $(date -Iseconds)" >> "$STAGE_LOG"

# ── Execute ──
if [ -n "$COMMAND" ]; then
  echo "Command: $COMMAND" >> "$STAGE_LOG"
  # Entorno mínimo: no se hereda nada salvo lo permitido (PIPELINE_ENV_ALLOW="A B")
  ENV_ARGS=(PATH="$PATH" HOME="${HOME:-/tmp}" LANG="${LANG:-C}" TMPDIR="${TMPDIR:-/tmp}")
  for v in ${PIPELINE_ENV_ALLOW:-}; do
    [[ "$v" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] && [ -n "${!v+x}" ] && ENV_ARGS+=("$v=${!v}")
  done
  CMD_FILE=$(mktemp "${TMPDIR:-/tmp}/pipeline-stage.XXXXXX")
  trap 'rm -f -- "$CMD_FILE"' EXIT
  printf '%s\n' "$COMMAND" > "$CMD_FILE"
  if timeout "$TIMEOUT" env -i "${ENV_ARGS[@]}" bash -o pipefail "$CMD_FILE" >> "$STAGE_LOG" 2>&1; then
    EXIT_CODE=0
  else
    EXIT_CODE=$?
    STATUS="failed"
  fi
  rm -f -- "$CMD_FILE"
elif [ -n "$AGENT" ]; then
  echo "Agent: $AGENT" >> "$STAGE_LOG"
  echo "Input: $INPUT" >> "$STAGE_LOG"
  # La ejecución de agentes la orquesta Claude: en modo autónomo no se ejecuta
  # y no se puede declarar éxito.
  echo "Agent stage requires Claude orchestration: not executed (unsupported in standalone mode)" >> "$STAGE_LOG"
  STATUS="unsupported"
  EXIT_CODE=2
else
  echo "Error: no --command or --agent specified" >> "$STAGE_LOG"
  STATUS="failed"
  EXIT_CODE=1
fi

END_TS=$(date +%s)
DURATION=$((END_TS - START_TS))

# ── Write result ──
cat > "$STAGE_RESULT" <<EOJSON
{
  "stage": "$NAME",
  "status": "$STATUS",
  "exit_code": $EXIT_CODE,
  "duration_seconds": $DURATION,
  "started": "$(date -d @$START_TS -Iseconds 2>/dev/null || date -r $START_TS -Iseconds 2>/dev/null || echo unknown)",
  "log": "stage-${NAME}.log"
}
EOJSON

echo "Completed: $STATUS (${DURATION}s)" >> "$STAGE_LOG"
echo "$STATUS"
exit $EXIT_CODE
