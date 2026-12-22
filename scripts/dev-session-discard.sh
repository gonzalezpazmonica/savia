#!/usr/bin/env bash
set -uo pipefail
# dev-session-discard.sh — Discard a dev-session cleanly
# Usage: dev-session-discard.sh <session-id> [reason]
# SPEC-048 Phase 1

BASE_DIR="${CLAUDE_PROJECT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
SESSIONS_DIR="$BASE_DIR/.claude/sessions"
DEV_SESSIONS_DIR="$BASE_DIR/output/dev-sessions"
DISCARD_LOG="$DEV_SESSIONS_DIR/discard-log.jsonl"

SESSION_ID="${1:-}"
REASON="${2:-manual discard}"

if [[ "$SESSION_ID" == "--help" || "$SESSION_ID" == "-h" ]]; then
  echo "Usage: dev-session-discard.sh <session-id> [reason]"
  echo "Discard a dev-session cleanly: remove lock, archive state, log the discard."
  exit 0
fi

# ── Validate arguments ────────────────────────────────────────────────────────
if [[ -z "$SESSION_ID" ]]; then
  echo "ERROR: session ID required"
  echo "Usage: dev-session-discard.sh <session-id> [reason]"
  exit 1
fi

# ── Validate ID format: no traversal, no separators ──────────────────────────
if [[ ! "$SESSION_ID" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ || "$SESSION_ID" == *..* ]]; then
  echo "ERROR: invalid session ID '$SESSION_ID' (allowed: letters, digits, . _ - ; no '..')"
  exit 1
fi

# ── Check session existence (lock file or state directory) ────────────────────
LOCK_FILE="$SESSIONS_DIR/${SESSION_ID}.lock"
STATE_DIR="$DEV_SESSIONS_DIR/$SESSION_ID"
STATE_FILE="$STATE_DIR/state.json"

for _p in "$LOCK_FILE" "$STATE_DIR" "$STATE_FILE" "$SESSIONS_DIR" "$DEV_SESSIONS_DIR" \
         "$BASE_DIR/output" "$BASE_DIR/.claude" "$DISCARD_LOG" "${STATE_FILE}.discarded"; do
  if [[ -L "$_p" ]]; then
    echo "ERROR: symlink not allowed in session path: $_p"
    exit 1
  fi
done
# Ruta canonica de los directorios existentes dentro del workspace.
_base_real="$(cd "$BASE_DIR" 2>/dev/null && pwd -P)" || { echo "ERROR: invalid workspace: $BASE_DIR"; exit 1; }
for _p in "$SESSIONS_DIR" "$DEV_SESSIONS_DIR"; do
  if [[ -d "$_p" ]]; then
    _c="$(cd "$_p" && pwd -P)"
    if [[ "$_c" != "$_base_real"/* ]]; then
      echo "ERROR: session dir outside workspace: $_c"
      exit 1
    fi
  fi
done

HAS_LOCK=false
HAS_STATE=false

if [[ -f "$LOCK_FILE" ]]; then
  HAS_LOCK=true
fi
if [[ -f "$STATE_FILE" ]]; then
  HAS_STATE=true
fi

if [[ "$HAS_LOCK" == "false" && "$HAS_STATE" == "false" ]]; then
  echo "ERROR: session '$SESSION_ID' not found"
  echo "  Checked: $LOCK_FILE"
  echo "  Checked: $STATE_FILE"
  exit 1
fi

# ── Refuse to discard a lock owned by a live process ─────────────────────────
if [[ "$HAS_LOCK" == "true" ]]; then
  LOCK_PID=$(python3 -c "
import json, sys
try:
    print(int(json.load(open(sys.argv[1])).get('pid', 0)))
except Exception:
    print(0)
" "$LOCK_FILE" 2>/dev/null || echo 0)
  if [[ "$LOCK_PID" =~ ^[0-9]+$ && "$LOCK_PID" -gt 0 ]] && kill -0 "$LOCK_PID" 2>/dev/null; then
    echo "ERROR: session '$SESSION_ID' is active (lock PID $LOCK_PID alive); stop it first"
    exit 1
  fi
fi

# ── Extract slice info from state file if available ───────────────────────────
SLICES_COMPLETED=0
SLICES_TOTAL=0

if [[ "$HAS_STATE" == "true" ]] && command -v python3 &>/dev/null; then
  SLICES_COMPLETED=$(python3 -c "
import json, sys
try:
    with open('$STATE_FILE') as f:
        d = json.load(f)
    print(sum(1 for s in d.get('slices', []) if s.get('status') in ('completed', 'verified')))
except (json.JSONDecodeError, FileNotFoundError, KeyError):
    print(0)
" 2>/dev/null || echo "0")
  SLICES_TOTAL=$(python3 -c "
import json, sys
try:
    with open('$STATE_FILE') as f:
        d = json.load(f)
    print(d.get('total_slices', len(d.get('slices', []))))
except (json.JSONDecodeError, FileNotFoundError, KeyError):
    print(0)
" 2>/dev/null || echo "0")
fi

# ── Ensure output directories exist ──────────────────────────────────────────
mkdir -p "$DEV_SESSIONS_DIR" || { echo "ERROR: cannot create $DEV_SESSIONS_DIR"; exit 1; }

# ── Write discard log entry ──────────────────────────────────────────────────
TIMESTAMP=$(date -u +"%Y-%m-%dT%H:%M:%SZ" 2>/dev/null || date +"%Y-%m-%dT%H:%M:%SZ")

_DS_SID="$SESSION_ID" _DS_REASON="$REASON" _DS_TS="$TIMESTAMP" \
  _DS_LOCK="$HAS_LOCK" _DS_STATE="$HAS_STATE" \
  _DS_DONE="$SLICES_COMPLETED" _DS_TOTAL="$SLICES_TOTAL" \
  python3 -c "
import json, os
entry = {
    'session_id': os.environ['_DS_SID'],
    'reason': os.environ['_DS_REASON'],
    'timestamp': os.environ['_DS_TS'],
    'had_lock': os.environ['_DS_LOCK'] == 'true',
    'had_state': os.environ['_DS_STATE'] == 'true',
    'slices_completed': int(os.environ['_DS_DONE']),
    'slices_total': int(os.environ['_DS_TOTAL'])
}
print(json.dumps(entry))
" >> "$DISCARD_LOG" 2>/dev/null

if [[ $? -ne 0 ]]; then
  # Si python3 falla, jq serializa. Sin ninguno de los dos no hay registro y no se toca nada.
  [[ "$SLICES_COMPLETED" =~ ^[0-9]+$ ]] || SLICES_COMPLETED=0
  [[ "$SLICES_TOTAL" =~ ^[0-9]+$ ]] || SLICES_TOTAL=0
  if ! jq -nc --arg sid "$SESSION_ID" --arg reason "$REASON" --arg ts "$TIMESTAMP" \
      --argjson lock "$HAS_LOCK" --argjson state "$HAS_STATE" \
      --argjson done "$SLICES_COMPLETED" --argjson total "$SLICES_TOTAL" \
      '{session_id: $sid, reason: $reason, timestamp: $ts, had_lock: $lock, had_state: $state,
        slices_completed: $done, slices_total: $total}' >> "$DISCARD_LOG" 2>/dev/null; then
    echo "ERROR: discard log not written ($DISCARD_LOG); lock and state left untouched"
    exit 1
  fi
fi

# ── Clean lock file ──────────────────────────────────────────────────────────
if [[ "$HAS_LOCK" == "true" ]]; then
  rm -f "$LOCK_FILE"
  echo "  Removed lock: $LOCK_FILE"
fi

# ── Archive state file ───────────────────────────────────────────────────────
if [[ "$HAS_STATE" == "true" ]]; then
  mv "$STATE_FILE" "${STATE_FILE}.discarded"
  echo "  Archived state: ${STATE_FILE}.discarded"
fi

# ── Summary ──────────────────────────────────────────────────────────────────
echo "OK: session '$SESSION_ID' discarded"
echo "  Reason: $REASON"
echo "  Lock removed: $HAS_LOCK"
echo "  State archived: $HAS_STATE"
echo "  Slices completed: $SLICES_COMPLETED/$SLICES_TOTAL"
exit 0
