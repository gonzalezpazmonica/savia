#!/usr/bin/env bash
# hashline-edit.sh — Safe edit wrapper with stale-file protection (SE-149)
#
# Usage: bash scripts/hashline-edit.sh <file_path> <old_string> <new_string> [expected_anchor_hash]
#   expected_anchor_hash: hash printed by `hashline-guard.sh anchor <file> <center line>`
#   at read time; if that context changed since, exit 1 and nothing is written.
#
# Exit codes:
#   0  — edit applied successfully
#   1  — file stale (hash mismatch)
#   2  — old_string not found in file
#   3  — internal error (guard failure included: fail-closed)
#
# Log: /tmp/hashline-edits.log
# Ref: SE-149, docs/rules/domain/hashline-edit-protocol.md

set -uo pipefail

LOG_FILE="${HASHLINE_LOG:-/tmp/hashline-edits.log}"
GUARD_SCRIPT="$(dirname "${BASH_SOURCE[0]}")/hashline-guard.sh"
BASH_BIN="${BASH:-bash}"

_die() { echo "ERROR: $*" >&2; exit 3; }
_log() {
  local ts; ts=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
  printf '%s\t%s\n' "$ts" "$*" >> "$LOG_FILE"
}

FILE="${1:-}"
OLD_STRING="${2:-}"
NEW_STRING="${3:-}"
EXPECTED_HASH="${4:-}"

[[ -z "$FILE" || -z "$OLD_STRING" ]] && _die "Usage: hashline-edit.sh <file> <old_string> <new_string> [expected_anchor_hash]"
[[ -f "$FILE" ]] || _die "file not found: $FILE"

# ── 1. Verify old_string exists ───────────────────────────────────────────────

FIRST_LINE=$(printf '%s' "$OLD_STRING" | head -1)
MATCH_LINENO=$(grep -nF -- "$FIRST_LINE" "$FILE" | awk -F: '{print $1}' | head -1)

if [[ -z "$MATCH_LINENO" ]]; then
  _log "FAIL\tfile=$FILE\tstatus=old_string_not_found"
  exit 2
fi

# ── 2. Generate anchor hash ───────────────────────────────────────────────────

OLD_LINE_COUNT=$(printf '%s' "$OLD_STRING" | wc -l)
CENTER_OFFSET=$(( (OLD_LINE_COUNT - 1) / 2 ))
CENTER_LINENO=$(( MATCH_LINENO + CENTER_OFFSET ))

ANCHOR_OUT=$("$BASH_BIN" "$GUARD_SCRIPT" anchor "$FILE" "$CENTER_LINENO") \
  || { _log "FAIL\tfile=$FILE\tstatus=anchor_failed"; exit 3; }
OLD_HASH=$(printf '%s' "$ANCHOR_OUT" | head -1)
[[ -n "$OLD_HASH" ]] || { _log "FAIL\tfile=$FILE\tstatus=anchor_empty"; exit 3; }

if [[ -n "$EXPECTED_HASH" && "$EXPECTED_HASH" != "$OLD_HASH" ]]; then
  _log "FAIL\tfile=$FILE\told_hash=$OLD_HASH\tstatus=stale_read_anchor"
  exit 1
fi

# ── 3. Re-verify hash (guard check) ───────────────────────────────────────────
# Context text = the lines the anchor hashed (printed after the hash line)
ANCHOR_TEXT=$(printf '%s\n' "$ANCHOR_OUT" | tail -n +2)

"$BASH_BIN" "$GUARD_SCRIPT" check "$FILE" "$ANCHOR_TEXT" "$OLD_HASH"
CHECK_EXIT=$?

# Fail-closed: only exit 0 from the guard allows the edit.
if [[ $CHECK_EXIT -eq 1 ]]; then
  _log "FAIL\tfile=$FILE\told_hash=$OLD_HASH\tstatus=stale"
  exit 1
elif [[ $CHECK_EXIT -eq 2 ]]; then
  _log "FAIL\tfile=$FILE\tstatus=anchor_not_found"
  exit 2
elif [[ $CHECK_EXIT -ne 0 ]]; then
  _log "FAIL\tfile=$FILE\tstatus=guard_error_$CHECK_EXIT"
  exit 3
fi

# ── 4. Apply edit: values travel as argv (never interpolated into code);
#      re-read + replace + write happen under an exclusive flock. ──────────────

# Payload travels as argv (never spliced into Python source) and is handled as
# bytes, so quotes, backslashes, $(...) and non-UTF-8 bytes stay literal.
# Read-modify-write runs under an exclusive flock on the target file so that
# concurrent edits of distinct strings both survive.
python3 - "$FILE" "$OLD_STRING" "$NEW_STRING" <<'PYEOF'
import fcntl, os, sys

file_path, old_str, new_str = (os.fsencode(a) for a in sys.argv[1:4])

with open(file_path, "r+b") as fh:
    fcntl.flock(fh, fcntl.LOCK_EX)
    content = fh.read()
    if old_str not in content:
        print("ERROR: old_string not in file after guard passed", file=sys.stderr)
        sys.exit(2)
    fh.seek(0)
    fh.write(content.replace(old_str, new_str, 1))
    fh.truncate()
PYEOF

EDIT_EXIT=$?

if [[ $EDIT_EXIT -ne 0 ]]; then
  _log "FAIL\tfile=$FILE\told_hash=$OLD_HASH\tstatus=apply_failed"
  exit 3
fi

# ── 5. Compute new hash & log ─────────────────────────────────────────────────

NEW_ANCHOR_OUT=$("$BASH_BIN" "$GUARD_SCRIPT" anchor "$FILE" "$CENTER_LINENO" 2>/dev/null || true)
NEW_HASH=$(printf '%s' "$NEW_ANCHOR_OUT" | head -1)

_log "OK\tfile=$FILE\told_hash=$OLD_HASH\tnew_hash=${NEW_HASH:-unknown}\tstatus=applied"
echo "OK: edit applied to $FILE"
