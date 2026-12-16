#!/usr/bin/env bash
# compress-agent-output.sh — Streaming compression of agent outputs (SPEC-041 P4)
# PostToolUse hook for Task — compresses outputs >200 tokens in active dev sessions
# async: true — never blocks main flow
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../../scripts/savia-env.sh"
export CLAUDE_PROJECT_DIR="${CLAUDE_PROJECT_DIR:-$SAVIA_WORKSPACE_DIR}"

# Only activate in multi-agent sessions (dev-session active or SDD_COMPRESS_AGENT_OUTPUT)
SESSION_STATE_DIR="output/dev-sessions"
DEV_SESSION_ACTIVE=false

# Check if there's an active dev-session with an implementing slice
if ls "$SESSION_STATE_DIR"/*/state.json 2>/dev/null | \
    xargs grep -l '"status": "implementing"' 2>/dev/null | grep -q .; then
    DEV_SESSION_ACTIVE=true
fi

# Allow env var override
if [[ "${SDD_COMPRESS_AGENT_OUTPUT:-false}" == "true" ]]; then
    DEV_SESSION_ACTIVE=true
fi

if [[ "$DEV_SESSION_ACTIVE" != "true" ]]; then
    exit 0
fi

# Read agent output from stdin
TOOL_OUTPUT=$(cat /dev/stdin 2>/dev/null || echo "")

if [[ -z "$TOOL_OUTPUT" ]]; then
    exit 0
fi

# Estimate tokens (rough: chars / 4)
CHAR_COUNT=${#TOOL_OUTPUT}
TOKEN_ESTIMATE=$((CHAR_COUNT / 4))

# Only compress if output > 200 tokens
if [[ $TOKEN_ESTIMATE -le 200 ]]; then
    exit 0
fi

# Save raw output to disk before compression
TS=$(date +%Y%m%dT%H%M%S)
RAW_DIR="output/dev-sessions/compressed-raw"
mkdir -p "$RAW_DIR"
RAW_FILE="$RAW_DIR/${TS}.txt"
echo "$TOOL_OUTPUT" > "$RAW_FILE"

# Generate compressed bullets via fast-tier model (speed over quality)
FAST_MODEL="$(savia_resolve_model fast 2>/dev/null || echo "fast")"
if printf '%s\n' "$TOOL_OUTPUT" | grep -Eq 'VERDICT|ERROR|FAIL|BLOQUEADO'; then
    BULLETS="$TOOL_OUTPUT"
elif ! BULLETS=$(echo "$TOOL_OUTPUT" | \
    claude -p "Compress this agent output to 5-8 structured bullet points. Include: action taken, files modified, key decisions/errors, state for next agent. Be concrete. Output ONLY the bullets, no preamble." \
    --model "$FAST_MODEL" 2>/dev/null) || [[ -z "$BULLETS" ]]; then
    BULLETS="$TOOL_OUTPUT"
fi

WORD_COUNT=$(echo "$BULLETS" | wc -w)
echo "<!-- COMPRESSED (${TOKEN_ESTIMATE} tokens → ${WORD_COUNT} words | raw: $RAW_FILE) -->"
echo "$BULLETS"
