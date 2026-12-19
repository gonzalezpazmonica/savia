#!/usr/bin/env bash
# sovereignty-decide.sh — SE-314 S2: decisión por umbral desde política YAML.
#
# Toma la salida de sovereignty-classify.sh (JSON) + destino (N1/N4) y decide
# la acción según config/sovereignty-thresholds.yaml. Los hard_block_rules
# SIEMPRE bloquean en N1 (fuga real), sin depender del LLM.
#
# Uso:
#   sovereignty-classify.sh ... | sovereignty-decide.sh [--context-path <path>] [--dest n1|n4]
#
# Salida (JSON): {action: ALLOW|WARN|BLOCK, reason, label, confidence, hard_block}
# Exit codes: 0 ALLOW/WARN, 1 BLOCK, 2 usage.
set -uo pipefail

REPO_ROOT="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
POLICY="$REPO_ROOT/config/sovereignty-thresholds.yaml"
DEST="n1"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --context-path) DEST="n1"; shift 2 ;;   # context-path público → n1
    --dest) DEST="$2"; shift 2 ;;
    *) echo "usage: sovereignty-decide.sh [--dest n1|n4]" >&2; exit 2 ;;
  esac
done
case "$DEST" in
  n1|n4) ;;
  *) echo "usage: sovereignty-decide.sh [--dest n1|n4]" >&2; exit 2 ;;
esac

INPUT=""
if [[ ! -t 0 ]]; then
  INPUT=$(cat 2>/dev/null)
fi
[[ -z "$INPUT" ]] && { echo "ERROR: salida de classifier requerida en stdin" >&2; exit 2; }

LABEL="$(printf '%s' "$INPUT" | jq -r '.label // empty' 2>/dev/null)"
CONF="$(printf '%s' "$INPUT" | jq -r '.confidence // 0' 2>/dev/null)"
DETS="$(printf '%s' "$INPUT" | jq -r '.deterministic_matches // []' 2>/dev/null)"

# Esquema de la salida del clasificador (fail-closed): objeto con label de la
# lista cerrada, confidence numérica en [0,1] y, si existe, deterministic_matches
# como lista de cadenas. Los campos extra se toleran pero nunca deciden.
# Sin esquema válido la decisión es BLOCK; solo una etiqueta válida llega a ALLOW.
SCHEMA_OK=false
if printf '%s' "$INPUT" | jq -e '
  type == "object"
  and (.label | type == "string" and IN("public","confidential","ambiguous"))
  and (.confidence | type == "number" and . >= 0 and . <= 1)
  and ((has("deterministic_matches") | not)
       or (.deterministic_matches | type == "array" and all(type == "string")))
' >/dev/null 2>&1; then
  SCHEMA_OK=true
fi

# Leer política YAML (python3 + yaml; sin dependencias)
# La ruta va por argv, nunca dentro del código Python.
POLICY_JSON="$(python3 -c '
import json, sys, yaml
print(json.dumps(yaml.safe_load(open(sys.argv[1]))))
' "$POLICY" 2>/dev/null)"
ALLOW_BELOW="$(printf '%s' "$POLICY_JSON" | jq -r '.allow_below // 0.70' 2>/dev/null)"
DEST_CFG="$(printf '%s' "$POLICY_JSON" | jq -c --arg d "$DEST" '.destinations[$d] // {}' 2>/dev/null)"

# num_ge <a> <b>: 0 si a >= b, 1 si a < b, 2 si alguno no es un número finito.
# Los valores (la confianza la escribe el clasificador) van por argv.
num_ge() {
  python3 -c '
import math, sys
try:
    a, b = float(sys.argv[1]), float(sys.argv[2])
except Exception:
    sys.exit(2)
if not (math.isfinite(a) and math.isfinite(b)):
    sys.exit(2)
sys.exit(0 if a >= b else 1)' "$1" "$2" 2>/dev/null
  local rc=$?
  (( rc <= 1 )) && return "$rc"
  return 2
}

# Hard block rules: deterministas SIEMPRE bloquean en N1
HARD_BLOCK=false
if [[ "$DEST" == "n1" ]]; then
  for rule in $(printf '%s' "$POLICY_JSON" | jq -r '.hard_block_rules[]?' 2>/dev/null); do
    if printf '%s' "$DETS" | grep -qF -- "$rule"; then
      HARD_BLOCK=true
    fi
  done
fi

# Decisión. Defecto cerrado: sin una rama que lo permita explícitamente, BLOCK.
ACTION="BLOCK"
REASON="invalid_classifier_output"
if [[ "$HARD_BLOCK" == "true" ]]; then
  ACTION="BLOCK"; REASON="hard_block_deterministic"
elif [[ "$SCHEMA_OK" != "true" ]]; then
  ACTION="BLOCK"; REASON="invalid_classifier_output"
elif [[ "$LABEL" == "public" ]]; then
  ACTION="ALLOW"; REASON="below_threshold"
elif [[ "$LABEL" == "confidential" ]]; then
  CB="$(printf '%s' "$DEST_CFG" | jq -r '.confidential_block_below // 0.90' 2>/dev/null)"
  num_ge "$CONF" "$CB"; rc=$?
  if (( rc == 0 )); then
    ACTION="BLOCK"; REASON="confidential_high_confidence"
  elif (( rc == 2 )); then
    # Fail-closed: confianza o umbral no numéricos no pueden acabar en ALLOW.
    ACTION="BLOCK"; REASON="invalid_confidence"
  else
    WARN_ABOVE="$(printf '%s' "$DEST_CFG" | jq -r '.warn_above // 0.70' 2>/dev/null)"
    num_ge "$CONF" "$WARN_ABOVE"; rc=$?
    if (( rc == 0 )); then
      ACTION="WARN"; REASON="confidential_medium_confidence"
    elif (( rc == 2 )); then
      ACTION="BLOCK"; REASON="invalid_confidence"
    else
      ACTION="ALLOW"; REASON="below_threshold"
    fi
  fi
elif [[ "$LABEL" == "ambiguous" ]]; then
  AMB_ACT="$(printf '%s' "$DEST_CFG" | jq -r '.ambiguous_action // "WARN"' 2>/dev/null)"
  case "$AMB_ACT" in
    ALLOW|WARN|BLOCK) ACTION="$AMB_ACT"; REASON="ambiguous" ;;
    *) ACTION="BLOCK"; REASON="invalid_policy" ;;
  esac
fi

# Salida con jq: label y confianza vienen del clasificador y no pueden añadir ni pisar claves.
jq -nc --arg a "$ACTION" --arg r "$REASON" --arg l "$LABEL" --arg c "${CONF:-0}" --arg h "$HARD_BLOCK" \
  '{action:$a, reason:$r, label:$l, confidence:($c | tonumber? // $c), hard_block:($h == "true")}' ||
  { printf '{"action":"BLOCK","reason":"output_error"}\n'; exit 1; }

if [[ "$ACTION" == "BLOCK" ]]; then
  exit 1
fi
exit 0
