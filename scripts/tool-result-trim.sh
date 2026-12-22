#!/usr/bin/env bash
# tool-result-trim.sh — Deterministic hard cap for tool result output
# Ref: SPEC-087 — Tool Result Trimming
# Usage: echo "content" | bash scripts/tool-result-trim.sh
#   Reads stdin, outputs trimmed content on stdout.
#   If content > TOOL_RESULT_MAX_CHARS (default 5000), keeps head + tail (20%) and appends message.
#   Exit 0 always (trimming is informational, never blocks).
set -uo pipefail

MAX_CHARS="${TOOL_RESULT_MAX_CHARS:-5000}"
# shellcheck source=lib/uint.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib/uint.sh" 2>/dev/null
# En subshell: un tope inválido (o sin librería) no bloquea, vuelve al valor por defecto.
(require_uint TOOL_RESULT_MAX_CHARS "$MAX_CHARS") || MAX_CHARS=5000

# Read all stdin
content=$(cat)

# If empty or within limit, pass through unchanged
if [[ -z "$content" ]] || [[ ${#content} -le $MAX_CHARS ]]; then
  printf '%s' "$content"
  exit 0
fi

# Truncate keeping head AND tail: a final error/verdict lives at the end.
# Kept content totals MAX_CHARS (head + tail), plus informational markers.
TAIL_CHARS=$(( MAX_CHARS / 5 ))
HEAD_CHARS=$(( MAX_CHARS - TAIL_CHARS ))
OMITTED=$(( ${#content} - MAX_CHARS ))
printf '%s' "${content:0:$HEAD_CHARS}"
printf '\n[...%s chars omitidos...]\n' "$OMITTED"
if [[ $TAIL_CHARS -gt 0 ]]; then printf '%s' "${content: -$TAIL_CHARS}"; fi
printf '\n[...truncado a %s chars]' "$MAX_CHARS"
exit 0
