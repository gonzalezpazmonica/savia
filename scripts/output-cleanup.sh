#!/usr/bin/env bash
# output-cleanup.sh — SE-101: Output directory retention policy
set -uo pipefail
#
# Lists (dry-run) or removes files in output/ older than SAVIA_OUTPUT_RETENTION_DAYS.
# Protected files and dirs are NEVER deleted regardless of age.
#
# Usage:
#   bash scripts/output-cleanup.sh [--dry-run]    # default: list only
#   bash scripts/output-cleanup.sh --execute       # delete after confirmation
#   SAVIA_OUTPUT_RETENTION_DAYS=30 bash scripts/output-cleanup.sh --execute
#
# Protected (never deleted):
#   output/anti-adulation-telemetry.jsonl
#   output/quality-gate-history.jsonl
#   output/pentesting/
#   output/baselines/
#   output/cleanup-log-*.txt
#
# Log: output/cleanup-log-YYYYMMDD.txt
#
# Ref: SE-101
# Safety: --dry-run is default; --execute requires explicit confirmation.

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
OUTPUT_DIR="$PROJECT_ROOT/output"

RETENTION_DAYS="${SAVIA_OUTPUT_RETENTION_DAYS:-90}"

MODE="dry-run"
if [[ $# -gt 0 ]]; then
  case "$1" in
    --dry-run)  MODE="dry-run" ;;
    --execute)  MODE="execute" ;;
    -h|--help)
      cat <<EOF
Usage: $0 [--dry-run|--execute]

  --dry-run   (default) List files older than RETENTION_DAYS without deleting
  --execute   Delete stale files after interactive confirmation

Env:
  SAVIA_OUTPUT_RETENTION_DAYS  Override retention (default: 90)

Protected (never deleted):
  output/anti-adulation-telemetry.jsonl
  output/quality-gate-history.jsonl
  output/pentesting/
  output/baselines/
  output/cleanup-log-*.txt
EOF
      exit 0 ;;
    *) echo "ERROR: unknown argument '$1'. Use --dry-run or --execute." >&2; exit 2 ;;
  esac
fi

if ! [[ "$RETENTION_DAYS" =~ ^[0-9]+$ ]] || [[ "$RETENTION_DAYS" -lt 1 ]]; then
  echo "ERROR: SAVIA_OUTPUT_RETENTION_DAYS must be a positive integer (got: $RETENTION_DAYS)" >&2
  exit 2
fi

[[ ! -d "$OUTPUT_DIR" ]] && { echo "ERROR: output dir not found: $OUTPUT_DIR" >&2; exit 2; }
# output/ como enlace redirigiría listado y borrado fuera del árbol.
if [[ -L "$OUTPUT_DIR" ]]; then
  echo "ERROR: output dir is a symlink, refusing: $OUTPUT_DIR" >&2
  exit 2
fi

TODAY_TS=$(date +%s)
CUTOFF_TS=$(( TODAY_TS - RETENTION_DAYS * 86400 ))

LOG_DATE=$(date +%Y%m%d)
LOG_FILE="$OUTPUT_DIR/cleanup-log-${LOG_DATE}.txt"

# Log: abrir UNA vez (fd 9) rechazando enlaces; el inode del fd debe ser el de la
# ruta sin seguir enlaces (cierra la carrera entre comprobar y abrir).
if [[ -L "$LOG_FILE" ]]; then
  echo "ERROR: log file is a symlink, refusing: $LOG_FILE" >&2
  exit 2
fi
exec 9>>"$LOG_FILE" || { echo "ERROR: cannot open log: $LOG_FILE" >&2; exit 2; }
if [[ -L "$LOG_FILE" ]] || \
   [[ "$(stat -L -c '%d:%i' /proc/self/fd/9 2>/dev/null)" != "$(stat -c '%d:%i' "$LOG_FILE" 2>/dev/null)" ]]; then
  echo "ERROR: log file changed while opening, refusing: $LOG_FILE" >&2
  exit 2
fi

PROTECTED_FILES=(
  "anti-adulation-telemetry.jsonl"
  "quality-gate-history.jsonl"
)
PROTECTED_PATTERNS=(
  "cleanup-log-"
)
PROTECTED_DIRS=(
  "pentesting"
  "baselines"
)

is_protected() {
  local filepath="$1"
  local relpath="${filepath#$OUTPUT_DIR/}"
  for pdir in "${PROTECTED_DIRS[@]}"; do
    [[ "$relpath" == "$pdir/"* || "$relpath" == "$pdir" ]] && return 0
  done
  local bn
  bn=$(basename "$filepath")
  for pf in "${PROTECTED_FILES[@]}"; do
    [[ "$bn" == "$pf" ]] && return 0
  done
  for pat in "${PROTECTED_PATTERNS[@]}"; do
    [[ "$bn" == ${pat}* ]] && return 0
  done
  return 1
}

STALE_FILES=()
while IFS= read -r -d '' f; do
  [[ ! -f "$f" ]] && continue
  is_protected "$f" && continue
  # Fail closed: un stat roto NO equivale a "muy antiguo" (auditoria 2026-12-11).
  if ! file_ts=$(stat -c '%Y' "$f" 2>/dev/null) || ! [[ "$file_ts" =~ ^[0-9]+$ ]]; then
    echo "ERROR: stat fallo sobre '$f'; abortando sin borrar nada" >&2
    exit 1
  fi
  if [[ "$file_ts" -lt "$CUTOFF_TS" ]]; then
    STALE_FILES+=("$f")
  fi
done < <(find "$OUTPUT_DIR" -maxdepth 3 -type f -print0 2>/dev/null)

stale_count=${#STALE_FILES[@]}

{
  echo "# output-cleanup.sh run — $(date -u '+%Y-%m-%dT%H:%M:%SZ')"
  echo "# Mode: $MODE | Retention: ${RETENTION_DAYS}d | Stale: $stale_count"
  echo ""
} >&9

if [[ "$stale_count" -eq 0 ]]; then
  echo "Mode: dry-run | No files older than ${RETENTION_DAYS} days found in output/"
  echo "# Result: nothing to do" >&9
  exit 0
fi

echo "Files older than ${RETENTION_DAYS} days (${stale_count} found):"
for f in "${STALE_FILES[@]}"; do
  rel="${f#$PROJECT_ROOT/}"
  file_ts=$(stat -c '%Y' "$f" 2>/dev/null) || { echo "ERROR: stat fallo sobre '$f'" >&2; exit 1; }
  age_days=$(( (TODAY_TS - file_ts) / 86400 ))
  printf "  [%3dd]  %s\n" "$age_days" "$rel"
  echo "  stale: $rel (${age_days}d)" >&9
done

if [[ "$MODE" == "dry-run" ]]; then
  echo ""
  echo "Dry-run complete. $stale_count file(s) would be deleted."
  echo "Run with --execute to delete after confirmation."
  echo "# Result: dry-run, no files deleted" >&9
  exit 0
fi

echo ""
printf "Delete %d files? [y/N] " "$stale_count"
read -r confirm
if [[ "$confirm" != "y" && "$confirm" != "Y" ]]; then
  echo "Aborted. No files deleted."
  echo "# Result: user aborted" >&9
  exit 1
fi

# Borrado sin carrera: recorre cada componente desde output/ con O_NOFOLLOW y
# desvincula relativo al descriptor del directorio. Un padre sustituido por un
# enlace tras listar falla en vez de seguirse.
safe_unlink() {
  python3 -I - "$OUTPUT_DIR" "$1" <<'PY' 2>/dev/null
import os, sys
root, path = sys.argv[1], sys.argv[2]
rel = os.path.relpath(path, root)
if rel.startswith(".."):
    sys.exit(1)
parts = rel.split(os.sep)
flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW
fd = os.open(root, flags)
try:
    for part in parts[:-1]:
        nfd = os.open(part, flags, dir_fd=fd)
        os.close(fd)
        fd = nfd
    import stat
    st = os.stat(parts[-1], dir_fd=fd, follow_symlinks=False)
    if not stat.S_ISREG(st.st_mode):
        sys.exit(1)
    os.unlink(parts[-1], dir_fd=fd)
finally:
    os.close(fd)
PY
}

# Revalida justo antes de borrar (mitiga TOCTOU: padre o fichero sustituidos por
# symlink entre el find y la baja). Reduce la ventana; no la elimina del todo.
OUTPUT_REAL="$(cd "$OUTPUT_DIR" && pwd -P)"
safe_to_delete() {
  local f="$1" parent
  [[ -f "$f" && ! -L "$f" ]] || return 1
  parent="$(cd "$(dirname "$f")" 2>/dev/null && pwd -P)" || return 1
  [[ "$parent" == "$OUTPUT_REAL" || "$parent" == "$OUTPUT_REAL"/* ]]
}
deleted=0
failed=0
for f in "${STALE_FILES[@]}"; do
  rel="${f#$PROJECT_ROOT/}"
  if ! safe_to_delete "$f"; then
    failed=$((failed + 1))
    echo "  SKIPPED (changed/outside output): $rel" >&9
    echo "WARNING: skipped $rel (symlink or moved outside output/)" >&2
    continue
  fi
  if safe_unlink "$f"; then
    deleted=$((deleted + 1))
    echo "  deleted: $rel" >&9
  else
    failed=$((failed + 1))
    echo "  FAILED:  $rel" >&9
    echo "WARNING: could not delete $rel" >&2
  fi
done

echo "Deleted $deleted file(s). $failed failed."
echo "Log: $LOG_FILE"
echo "# Result: deleted=$deleted failed=$failed" >&9
