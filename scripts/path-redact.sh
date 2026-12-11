#!/usr/bin/env bash
set -uo pipefail
# path-redact.sh — Redact absolute paths containing $HOME from text
#
# Prevents PII leakage via filesystem paths in agent output, logs, and
# persisted artifacts. Replaces $HOME paths with ~/ and strips other
# identifying path prefixes.
#
# Learned from multica-ai/multica: they redact $HOME/username before
# persisting agent results.
#
# Usage:
#   echo "text" | bash scripts/path-redact.sh         # stdin mode
#   bash scripts/path-redact.sh file.txt               # file mode (in-place)
#   bash scripts/path-redact.sh --check file.txt       # check only, exit 1 if found

die() { echo "ERROR: $*" >&2; exit 2; }

# Build redaction patterns from environment
HOME_DIR="${HOME:-}"
[[ -z "$HOME_DIR" ]] && HOME_DIR=$(eval echo "~") || true
USERNAME=$(basename "$HOME_DIR")
# Patterns to redact (most specific first, built from env vars only)
PATTERNS=(
  "$HOME_DIR"
  "$(dirname "$HOME_DIR")/$USERNAME"
  "/Users/$USERNAME"
  "C:\\\\Users\\\\$USERNAME"
  "C:/Users/$USERNAME"
  "${HOME_DIR//\//%2F}"
  "${HOME_DIR//\//%2f}"
)
# Rutas Windows con cualquier usuario (independiente del HOME local), con
# separadores literales o codificados (%5C = \\, %2F = /).
WIN_SEP='([\\/]|%5[Cc]|%2[Ff])+'
WIN_RE="[A-Za-z]:${WIN_SEP}Users${WIN_SEP}[^\\/%[:space:]\"']+"

redact_text() {
  local text="$1"
  for pat in "${PATTERNS[@]}"; do
    text="${text//$pat/\~}"
  done
  text=$(printf '%s' "$text" | sed -E "s#${WIN_RE}#~#g") || die "sed failed"
  echo "$text"
}

cmd_check() {
  local file="$1"
  [[ -f "$file" ]] || die "File not found: $file"
  local found=0
  for pat in "${PATTERNS[@]}"; do
    grep -qF -- "$pat" "$file"
    case $? in
      0) echo "FOUND: $pat in $file"; found=1 ;;
      1) ;;
      *) die "grep failed reading $file" ;;
    esac
  done
  grep -qE -- "$WIN_RE" "$file"
  case $? in
    0) echo "FOUND: ruta Windows de usuario en $file"; found=1 ;;
    1) ;;
    *) die "grep failed reading $file" ;;
  esac
  return "$found"
}

cmd_redact_file() {
  local file="$1"
  [[ -f "$file" ]] || die "File not found: $file"
  local tmp; tmp=$(mktemp)
  local content; content=$(cat "$file")
  redact_text "$content" > "$tmp"
  if ! diff -q "$file" "$tmp" >/dev/null 2>&1; then
    mv "$tmp" "$file"
    echo "REDACTED: $file"
  else
    rm "$tmp"
    echo "CLEAN: $file"
  fi
}

cmd_stdin() {
  local text; text=$(cat)
  redact_text "$text"
}

case "${1:-}" in
  --check)
    shift
    [[ -z "${1:-}" ]] && die "Usage: path-redact.sh --check FILE"
    cmd_check "$1"
    ;;
  "")
    cmd_stdin
    ;;
  *)
    if [[ -f "$1" ]]; then
      cmd_redact_file "$1"
    else
      die "Unknown argument: $1. Usage: path-redact.sh [--check] [FILE]"
    fi
    ;;
esac
