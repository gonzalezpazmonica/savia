#!/usr/bin/env bash
# session-registry.sh — Session coordination registry (SE-229 Slice 1)
# Manages ~/.savia/active-sessions.jsonl with flock-protected writes.
# Usage: session-registry.sh <command> [options]
set -uo pipefail

SAVIA_DIR="${HOME}/.savia"
SESSIONS_FILE="${SAVIA_DIR}/active-sessions.jsonl"
LOCK_FILE="${SAVIA_DIR}/active-sessions.lock"
STALE_SECONDS=600  # 10 minutes
LOCK_WAIT_SECONDS=20  # the lock covers read and write: leave room on a loaded host
REWRITE="$(dirname "${BASH_SOURCE[0]}")/session-registry-rewrite.py"

# ── Ensure ~/.savia/ exists ───────────────────────────────────────────────────
mkdir -p "$SAVIA_DIR"

# ── JSON helpers (prefer jq; fallback to python3) ────────────────────────────
_json_get() {
  local json="$1" key="$2"
  if command -v jq >/dev/null 2>&1; then
    printf '%s' "$json" | jq -r ".$key // empty" 2>/dev/null
  else
    python3 -c "
import sys, json
try:
    d = json.loads(sys.argv[1])
    v = d.get('$key','')
    print(v if v is not None else '', end='')
except Exception:
    pass
" "$json" 2>/dev/null
  fi
}

_json_build() {
  # Args: key=value pairs, space-separated (values must not contain newlines)
  local kv_string="$1"
  if command -v jq >/dev/null 2>&1; then
    # Build via jq null reduction
    local obj='{}'
    while IFS='=' read -r k v; do
      obj=$(printf '%s' "$obj" | jq --arg k "$k" --arg v "$v" '. + {($k): $v}')
    done <<< "${kv_string// /$'\n'}"
    printf '%s' "$obj"
  else
    python3 - "$kv_string" <<'PYEOF'
import sys, json
kv_string = sys.argv[1]
d = {}
for pair in kv_string.split('\t'):
    if '=' in pair:
        k, v = pair.split('=', 1)
        d[k] = v
print(json.dumps(d), end='')
PYEOF
  fi
}

_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }

_now_epoch() { date +%s; }

_iso_to_epoch() {
  local iso="$1"
  if date -d "$iso" +%s 2>/dev/null; then return; fi
  python3 -c "
import sys
from datetime import datetime, timezone
dt = datetime.strptime(sys.argv[1], '%Y-%m-%dT%H:%M:%SZ').replace(tzinfo=timezone.utc)
print(int(dt.timestamp()))
" "$iso" 2>/dev/null || echo 0
}

# ── Lock ─────────────────────────────────────────────────────────────────────
# SE-392 S5: every command that writes reads and writes under this one lock, so a
# claim cannot be granted twice nor be lost by a concurrent rewrite.
_with_lock() {
  (
    flock -w "$LOCK_WAIT_SECONDS" 200 || { echo "ERROR: flock timeout" >&2; exit 1; }
    "$@"
  ) 200>"$LOCK_FILE"
}

# One python3 pass per command: a jq per line held the lock past its own timeout.
_rewrite() {  # $1 = claim|register|release|heartbeat|gc  $2 = session  $3 = branch  rest: op args
  python3 -I -S "$REWRITE" "$SESSIONS_FILE" "$STALE_SECONDS" "$1" "${2:-}" "${3:-}" "${@:4}"
}

# ── Subcommand: register ──────────────────────────────────────────────────────
cmd_register() {
  local session_id="" nido="" branch="" task="" worktree=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --session)           session_id="$2"; shift 2 ;;
      --nido)              nido="$2";       shift 2 ;;
      --branch)            branch="$2";     shift 2 ;;
      --task)              task="$2";       shift 2 ;;
      --worktree)          worktree="$2";   shift 2 ;;
      *) shift ;;
    esac
  done

  if [[ -z "$session_id" ]]; then
    echo "ERROR: --session <id> required" >&2; exit 1
  fi

  # Idempotency: if session_id already exists with status=active, update heartbeat
  if [[ -f "$SESSIONS_FILE" ]]; then
    local existing
    existing=$(grep "\"session_id\":\"${session_id}\"" "$SESSIONS_FILE" 2>/dev/null | tail -1)
    if [[ -n "$existing" ]]; then
      local existing_status
      existing_status=$(_json_get "$existing" status)
      if [[ "$existing_status" == "active" ]]; then
        # Heartbeat, and fill what a previous claim left empty.
        local fsp=""
        [[ -n "$nido" ]] && fsp="${HOME}/.savia/focal-state/${nido}.json"
        _rewrite register "$session_id" "$branch" "$nido" "$task" "$worktree" "$fsp"
        return
      fi
    fi
  fi

  _append_entry "$session_id" "$nido" "$branch" "$task" "$worktree"
}

# Caller holds the lock.
_append_entry() {
  local session_id="$1" nido="$2" branch="$3" task="$4" worktree="$5"
  local now; now=$(_now_iso)

  # SE-230: focal_state_path field
  local focal_state_path="${HOME}/.savia/focal-state/${nido}.json"

  # Build JSON line (tab-separated k=v for python fallback)
  if command -v jq >/dev/null 2>&1; then
    local entry
    entry=$(jq -cn \
      --arg sid "$session_id" \
      --arg pid "$$" \
      --arg nido "$nido" \
      --arg branch "$branch" \
      --arg task "$task" \
      --arg worktree "$worktree" \
      --arg now "$now" \
      --arg fsp "$focal_state_path" \
      '{session_id:$sid, pid:$pid, nido:$nido, branch:$branch, task:$task, worktree:$worktree, started_at:$now, heartbeat_at:$now, status:"active", focal_state_path:$fsp}')
  else
    local entry
    entry=$(python3 -c "
import sys, json, os
d = {
  'session_id': sys.argv[1],
  'pid':        str(os.getppid()),
  'nido':       sys.argv[2],
  'branch':     sys.argv[3],
  'task':       sys.argv[4],
  'worktree':   sys.argv[5],
  'started_at': sys.argv[6],
  'heartbeat_at': sys.argv[6],
  'status':     'active',
  'focal_state_path': sys.argv[7],
}
print(json.dumps(d))
" "$session_id" "$nido" "$branch" "$task" "$worktree" "$now" "$focal_state_path")
  fi

  printf '%s\n' "$entry" >> "$SESSIONS_FILE"
}

# ── Subcommand: list ──────────────────────────────────────────────────────────
cmd_list() {
  if [[ ! -f "$SESSIONS_FILE" ]]; then
    echo "No active sessions."
    return 0
  fi

  local now_epoch; now_epoch=$(_now_epoch)
  local found=0

  printf "%-36s %-20s %-30s %-10s %s\n" "SESSION_ID" "NIDO" "BRANCH" "STATUS" "TASK"
  printf '%s\n' "$(printf '─%.0s' {1..110})"

  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    local status hb_iso hb_epoch age
    status=$(_json_get "$line" status)
    [[ "$status" != "active" ]] && continue

    hb_iso=$(_json_get "$line" heartbeat_at)
    hb_epoch=$(_iso_to_epoch "$hb_iso")
    age=$(( now_epoch - hb_epoch ))
    [[ "$age" -ge "$STALE_SECONDS" ]] && continue

    local sid nido branch task
    sid=$(_json_get "$line" session_id)
    nido=$(_json_get "$line" nido)
    branch=$(_json_get "$line" branch)
    task=$(_json_get "$line" task)

    printf "%-36s %-20s %-30s %-10s %s\n" \
      "${sid:0:36}" "${nido:0:20}" "${branch:0:30}" "active" "${task:0:50}"
    found=$(( found + 1 ))
  done < "$SESSIONS_FILE"

  if [[ "$found" -eq 0 ]]; then
    echo "No active sessions."
  fi
}

# ── Subcommand: claim ─────────────────────────────────────────────────────────
# Runs under the lock: the check and the reservation are one step (SE-392 AC4).
cmd_claim() {
  local branch="" session_id=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --branch)  branch="$2";     shift 2 ;;
      --session) session_id="$2"; shift 2 ;;
      *) shift ;;
    esac
  done

  if [[ -z "$branch" || -z "$session_id" ]]; then
    echo "ERROR: --branch and --session required" >&2; exit 1
  fi

  local rc=0
  _rewrite claim "$session_id" "$branch" || rc=$?
  case "$rc" in
    0)  return 0 ;;
    10) _append_entry "$session_id" "" "$branch" "" "" ;;  # free: reserve it
    *)  exit 1 ;;
  esac
}

# ── Subcommand: release ───────────────────────────────────────────────────────
cmd_release() {
  local session_id=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --session) session_id="$2"; shift 2 ;;
      *) shift ;;
    esac
  done

  if [[ -z "$session_id" ]]; then
    echo "ERROR: --session <id> required" >&2; exit 1
  fi

  if [[ ! -f "$SESSIONS_FILE" ]]; then return 0; fi
  _rewrite release "$session_id"
}

# ── Subcommand: heartbeat ─────────────────────────────────────────────────────
cmd_heartbeat() {
  local session_id=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --session) session_id="$2"; shift 2 ;;
      *) shift ;;
    esac
  done

  if [[ -z "$session_id" ]]; then
    echo "ERROR: --session <id> required" >&2; exit 1
  fi

  if [[ ! -f "$SESSIONS_FILE" ]]; then return 0; fi
  _rewrite heartbeat "$session_id"
}

# ── Subcommand: gc ────────────────────────────────────────────────────────────
cmd_gc() {
  if [[ ! -f "$SESSIONS_FILE" ]]; then return 0; fi
  _rewrite gc
}

# ── Dispatch ──────────────────────────────────────────────────────────────────
COMMAND="${1:-}"
shift || true

case "$COMMAND" in
  register)  _with_lock cmd_register "$@" ;;
  list)      cmd_list "$@" ;;
  claim)     _with_lock cmd_claim "$@" ;;
  release)   _with_lock cmd_release "$@" ;;
  heartbeat) _with_lock cmd_heartbeat "$@" ;;
  gc)        _with_lock cmd_gc "$@" ;;
  *)
    echo "Usage: session-registry.sh <register|list|claim|release|heartbeat|gc> [options]" >&2
    exit 1
    ;;
esac
